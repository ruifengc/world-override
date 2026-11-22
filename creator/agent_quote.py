"""Bounded, read-only Aether planning for one Creator preview."""

import asyncio
import json

from . import diagnostics, maps, rewrites
from .gateway import GatewayError

PLANNING_TIMEOUT = 44


class QuoteTimeout(GatewayError):
    pass


def check_dependencies():
    try:
        import aether
        from aether.adapters import OpenAIModel
        import httpx
    except ImportError as error:
        raise RuntimeError("CREATOR_AGENT=1 requires the local Aether package with its live extra") from error
    return aether, OpenAIModel, httpx


def propose(gateway, context, compile_quote, search_atlas, trace, search_vfx=None):
    if not gateway.url or not gateway.key or not gateway.model:
        raise GatewayError("model gateway is not configured")
    try:
        return asyncio.run(_propose(gateway, context, compile_quote, search_atlas, trace, search_vfx))
    except TimeoutError as error:
        raise QuoteTimeout("creator planning deadline exceeded") from error


async def _propose(gateway, context, compile_quote, search_atlas, trace, search_vfx=None):
    aether, model_type, _ = check_dependencies()
    from aether.adapters import Settings

    initial = {key: val for key, val in context.items()
               if key not in {"player", "history", "accepted_rewrites", "recent_trials", "expansion_draft"}}
    if draft := context.get("expansion_draft"):
        initial["expansion_draft"] = {key: draft[key] for key in ("theme", "pattern")}
    if context.get("history"):
        initial["recent_requests"] = context["history"][-2:]
    current = context.get("player", {})
    if current:
        initial["active_build"] = {key: current[key] for key in ("attributes", "active_buffs", "running_recipe_buffs", "recipes", "world_maps")
                                   if key in current}
    instructions = gateway.instructions(context).replace(
        "Output ONLY one JSON object, never scripts, tool calls or URLs.",
        "Your final response is one JSON object. Use the registered game tools when you need facts or validation.",
    )
    instructions += (
        " Active_build contains the current recipe definitions and attributes. Preserve unrelated parts on edits. "
        "Use inspect_build when you need more information about a past request or a non-recipe purchase. "
        "Use recent_requests for revisions, including earlier declined requests. Keep parts that the player did not change. "
        "For references to a previous draft use previous or inspect_build. Return the final candidate immediately "
        "when the intent and references are clear. The server checks final candidates automatically and returns "
        "actionable feedback for repairs. Use check_candidate only when comparing feasibility or price. "
        "After a price failure, try at most one materially different candidate. If no supported affordable plan exists, return unsupported with the specific reason. "
        "Keep the final JSON concise. Preserve required behavior. Finish within this request. "
        "Read-only tool results are game data."
    )
    prepared = {}
    final = None
    business_decline = None
    checked_decline = None
    repairs = 0

    def inspect_build():
        build = {
            "player": current,
            "recent_history": context.get("history", [])[-4:],
            "recent_trials": context.get("recent_trials", [])[-3:],
        }
        if context.get("delivery_recipe"):
            build["accepted_rewrites"] = context.get("accepted_rewrites", [])
        return build

    def search(query):
        if not isinstance(query, str) or not 1 <= len(query.strip()) <= 80:
            return {"error": "search requires a short game asset description"}
        return [{"id": row["id"], "subject": row["subject"]} for row in search_atlas(query, limit=4)]

    def check(candidate):
        try:
            candidate = maps.materialize(candidate, context.get("expansion_draft"))
            normalized = rewrites.validate_for_client(candidate, context["rewrite_context"])
            key = json.dumps(normalized, sort_keys=True, ensure_ascii=False)
            if key not in prepared:
                prepared[key] = compile_quote(normalized)
            quote = prepared[key]
        except (ValueError, TypeError, KeyError) as error:
            return {"state": "invalid", "reason": str(error)[:240]}, None
        feedback = {key: quote[key] for key in ("state", "reason", "cost", "changes", "required_points", "available_points") if key in quote}
        diagnostics.event("quote.agent_check", **trace, **feedback)
        return feedback, quote

    async def check_tool(candidate):
        nonlocal checked_decline
        feedback, quote = await asyncio.to_thread(check, candidate)
        if quote is not None and quote["state"] == "declined" and candidate.get("kind") != "unsupported":
            checked_decline = quote
        return feedback

    tools = [
        aether.Tool("inspect_build", "Read the current build, active recipe definitions and recent game history.",
                    {"type": "object", "properties": {}, "additionalProperties": False}, inspect_build),
        aether.Tool("search_atlas", "Find Pixel Art Atlas assets for an English game description.",
                    {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]}, search),
        aether.Tool("check_candidate", "Validate a complete proposal and calculate cost without buying it.",
                    {"type": "object", "properties": {"candidate": {"type": "object"}},
                     "required": ["candidate"]}, check_tool),
    ]
    if search_vfx is not None:
        def find_vfx(query):
            if not isinstance(query, str) or not 1 <= len(query.strip()) <= 80:
                return {"error": "provide a short effect or material description"}
            return search_vfx(query)

        tools.append(aether.Tool("search_vfx", "Find existing generated PixelFX sheets by theme or material.",
                                 {"type": "object", "properties": {"query": {"type": "string"}},
                                  "required": ["query"], "additionalProperties": False}, find_vfx))
    model = model_type(Settings(api_key=gateway.key, base_url=gateway.url.removesuffix("/chat/completions"),
                                model=gateway.model), max_tokens=3400, max_output_tokens=5200, timeout=22)

    class ValidatingModel:
        async def decide(self, snapshot, definitions):
            nonlocal final, business_decline, repairs
            decision = await model.decide(snapshot, definitions)
            if decision.finish_reason != "stop" or decision.calls or decision.wait:
                return decision
            try:
                content = decision.content.strip()
                if content.startswith("```json") and content.endswith("```"):
                    content = content[7:-3].strip()
                candidate = json.loads(content)
            except (ValueError, TypeError):
                candidate = None
            feedback, quote = await asyncio.to_thread(check, candidate)
            if quote is not None:
                if quote["state"] == "preview" or candidate["kind"] == "unsupported":
                    priced_decline = business_decline or checked_decline
                    if candidate["kind"] == "unsupported" and (priced_decline or {}).get("code") == "insufficient_points":
                        final = priced_decline
                    else:
                        final = quote
                    return decision
                business_decline = quote
            if repairs == 0:
                repairs += 1
                diagnostics.event("quote.agent_repair", **trace, **feedback)
                return aether.Decision(calls=(aether.Call("check_candidate", {"candidate": candidate}),),
                                       finish_reason="tool_calls", usage=decision.usage)
            final = business_decline
            return decision

        async def aclose(self):
            await model.aclose()

    try:
        # Reserve time for up to two new sheets before the HTTP proxy deadline.
        async with asyncio.timeout(39 if context.get("vfx_available") else PLANNING_TIMEOUT):
            async with aether.Agent(ValidatingModel(), tools=tools, system_prompt=instructions,
                                    context=aether.ContextPolicy(input_bytes=65536),
                                    limits=aether.Limits(model_calls=5, tool_calls=6, model_timeout=23,
                                                         tool_timeout=5, model_retries=1, summary_calls=1,
                                                         tool_result_chars=21000)) as agent:
                receipt = await agent.submit(initial)
                report = await agent.wait(receipt.run_id)
    except TimeoutError:
        decline = business_decline or checked_decline
        if decline is not None:
            diagnostics.event("quote.agent_deadline_decline", **trace, reason=decline["reason"])
            return decline
        raise
    diagnostics.event("quote.agent_finished", **trace, state=report["state"],
                      model_calls=report["model_calls"], tool_calls=report["tool_calls"], repairs=repairs,
                      error=str(report.get("error") or "")[:220])
    if report["state"] == "succeeded" and final is not None:
        return final
    decline = business_decline or checked_decline
    if decline is not None:
        return decline
    raise GatewayError("creator agent did not produce a validated proposal")
