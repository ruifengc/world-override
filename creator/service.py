"""Game backend workflows for rule purchases, run records and content delivery."""

import hashlib
import json
import re
import time
from pathlib import Path

from . import agent_quote, diagnostics, maps, recipes, rewrites
from .access import AccessError, AccessStore
from .atlas import Atlas
from .gateway import Gateway, GatewayError
from .lighting import RULES, cost, fit_budget, plain_text
from .protocol import request_context
from .vfx import PixelEffects
from .runs import RunStore, validate_run_id


class CreatorService:
    def __init__(self, data_dir: Path, atlas_path: Path, gateway: Gateway, *, agent_enabled: bool):
        database = data_dir / "access.sqlite3"
        self.access = AccessStore(database)
        self.atlas = Atlas(atlas_path, data_dir / "atlas")
        self.vfx = PixelEffects(data_dir)
        self.gateway = gateway
        self.agent_enabled = agent_enabled
        if self.agent_enabled:
            agent_quote.check_dependencies()
        self.runs = RunStore(database)

    def preview(self, key_id, body):
        if isinstance(body, dict) and 'op' in body:
            return self._run_operation(key_id, body)
        request_id, context = request_context(body)
        run_id = validate_run_id(body['run_id']) if 'run_id' in body else None
        fingerprint = hashlib.sha256(json.dumps([run_id, context] if run_id else context, sort_keys=True, ensure_ascii=False).encode()).hexdigest()
        ticket = self.access.reserve(key_id, request_id, fingerprint)
        trace = {"key_id": key_id, "run_id": run_id, "request_id": request_id}
        if ticket["state"] == "replay":
            diagnostics.event("quote.replay", **trace)
            return self._record_quote(key_id, run_id, request_id, context['request'], ticket['result'], ticket['remaining'])

        reservation = ticket["reservation"]
        started = time.monotonic()
        try:
            if run_id:
                context['history'] = self.runs.context(key_id, run_id, limit=12)
                recent_ids = {entry['request_id'] for entry in context['history']}
                context['accepted_rewrites'] = [entry for entry in
                    self.runs.context(key_id, run_id, accepted_only=True, limit=16)
                    if entry['request_id'] not in recent_ids]
                context['recent_trials'] = self.runs.trials(key_id, run_id)
            if context.get("rewrite_context", {}).get("world_maps"):
                recent_maps = context.get("player", {}).get("world_maps", [])
                context["expansion_draft"] = maps.expansion_draft(
                    request_id, recent_maps[-1]["theme"] if recent_maps else None)
            context["vfx_available"] = self.vfx.available and bool(context.get("rewrite_context", {}).get("recipe_vfx"))
            diagnostics.event("quote.model_input", **trace, model=getattr(self.gateway, "model", None), context=context)
            if context.get("rewrite_context", {}).get("recipes") and self.agent_enabled:
                result = agent_quote.propose(self.gateway, context, lambda candidate: self._compile_quote(request_id, context, candidate), self.atlas.search, trace, self._search_vfx(context))
            else:
                candidate = self.gateway.propose(context)
                diagnostics.event("quote.model_proposal", **trace, proposal=candidate)
                result = self._compile_quote(request_id, context, candidate)
            result = self._render_recipe_vfx(result)
            self.access.complete(key_id, request_id, reservation, result)
        except Exception as error:
            self.access.release(key_id, request_id, reservation)
            diagnostics.event("quote.failed", **trace, elapsed_ms=round((time.monotonic() - started) * 1000),
                              error=type(error).__name__, detail=str(error)[:240],
                              cause=str(error.__cause__)[:240] if error.__cause__ else None)
            raise
        diagnostics.event("quote.completed", **trace, elapsed_ms=round((time.monotonic() - started) * 1000), result=result)
        return self._record_quote(key_id, run_id, request_id, context['request'], result, ticket['remaining'])

    def _compile_quote(self, request_id, context, candidate):
        if "recipe" in candidate:
            active = {recipe["id"] for recipe in context.get("player", {}).get("recipes", [recipes.DEFAULT])}
            if candidate["recipe"]["id"] not in active and len(active) >= recipes.SCHEMA["max_active"] + 1:
                return {"state": "declined", "reason": "已达到生效规则数量上限，可以修改现有配方。"}
        if candidate["kind"] == "unsupported":
            result = {"state": "declined", "reason": candidate["reason"]}
        else:
            expanded = "rewrite_context" in context
            if candidate["kind"] == "rewrite" and not expanded:
                raise GatewayError("gateway produced an invalid proposal")
            plan, changes = (rewrites.fit_budget(candidate, context["balance"], context["rewrite_context"])
                             if expanded else fit_budget(candidate, context["balance"]))
            if plan is None:
                if candidate.get("recipe") and not any(candidate.get(field) for field in
                                                        ("stats", "buffs", "light", "challenge", "spawns", "diy", "entity")):
                    required = recipes.cost(candidate["recipe"])
                    available = context["balance"] if context["rewrite_context"]["opened"] or rewrites.can_open(candidate) else max(0, context["balance"] - rewrites.RULES["light_reserve"])
                    if required > available:
                        return {"state": "declined", "required_points": required, "available_points": available,
                                "reason": f"这份规则配方需要 {required} 点异常值，当前可用 {available} 点。"}
                reason = "当前配置无法在可用异常值和累计上限内完成这次覆写。"
                if expanded and candidate.get('challenge') and not context['rewrite_context']['opened']:
                    reason = "先用光源开启维护通道，再创建挑战。"
                elif changes and changes[-1].startswith(('异常值不足以', '无限空中跳跃', '已拥有无限空中跳跃')):
                    reason = changes[-1] + "。"
                result = {"state": "declined", "reason": reason}
                if reason.startswith('无限空中跳跃') and '当前可用' in reason:
                    result["code"] = "insufficient_points"
            else:
                light = plan.get("light") if plan["kind"] == "rewrite" else plan
                sprite_id = None
                if light and not (light["mode"] == "screen" and "sun" in light["search"].casefold().split()):
                    matches = self.atlas.search(light["search"], limit=3) or self.atlas.search("lantern", limit=1)
                    sprite_id = matches[0]["id"] if matches else None
                if sprite_id is not None:
                    self.atlas.png(sprite_id)
                result = {
                    "state": "preview",
                    "version": RULES["version"],
                    "request_id": request_id,
                    "balance": context["balance"],
                    "plan": plan,
                    "cost": rewrites.cost(plan) if expanded else cost(plan),
                    "changes": changes,
                    "sprite_id": sprite_id,
                }
                follower = plan.get("entity", {})
                if follower.get("appearance") == "atlas":
                    selected = self._pet_asset(follower["search"])
                    if selected is None:
                        result = {"state": "declined", "reason": "像素图鉴没有找到匹配的宠物外观。可以换个描述或选另一种。"}
                    else:
                        result["entity_sprite_id"] = selected
                if result['state'] == 'preview' and plan.get("diy"):
                    art = [[self._pet_asset(action["search"]) for action in rule["actions"] if action["op"] == "spawn"]
                           for rule in plan["diy"]["rules"]]
                    if any(sprite is None for row in art for sprite in row):
                        result = {"state": "declined", "reason": "找不到DIY造物指定的外观，请换一个素材描述。"}
                    else:
                        result["diy_sprites"] = art
                if result['state'] == 'preview' and plan.get('spawns'):
                    result['event_sprites'] = [self._event_assets(spawn) for spawn in plan['spawns']]
        if result["state"] == "preview" and "recipe" in result["plan"]:
            try:
                result["recipe_sprites"] = self._resolve_recipe_assets(result["plan"]["recipe"])
            except ValueError as error:
                return {"state": "declined", "reason": str(error)}
        return result

    def deliver_recipe(self, key_id, run_id, prompt, candidate=None):
        options = rewrites.validate_context(self.runs.recipe_delivery_context(key_id, run_id))
        context = {
            "request": plain_text(prompt, 420), "scene": "A developer-directed game recipe delivery.",
            "vfx_available": self.vfx.available and options["recipe_vfx"],
            "delivery_recipe": True, "balance": 100_000, "rewrite_context": options,
            "history": self.runs.context(key_id, run_id, limit=12),
            "accepted_rewrites": self.runs.context(key_id, run_id, accepted_only=True, limit=16),
        }
        def compile_delivery(plan):
            if plan["kind"] == "unsupported":
                return {"state": "declined", "reason": plan["reason"]}
            if (set(plan) != {"kind", "name", "light", "stats", "buffs", "recipe"}
                    or plan["light"] or plan["stats"] or plan["buffs"]):
                raise ValueError("Recipe delivery must contain one gameplay recipe")
            return {"state": "preview", "plan": plan, "cost": 0,
                    "recipe_sprites": self._resolve_recipe_assets(plan["recipe"])}

        trace = {"key_id": key_id, "run_id": run_id, "mode": "recipe_delivery"}
        if candidate is None and self.agent_enabled:
            quote = agent_quote.propose(self.gateway, context, compile_delivery, self.atlas.search, trace, self._search_vfx(context))
        else:
            if candidate is None:
                candidate = self.gateway.propose(context)
            quote = compile_delivery(rewrites.validate_for_client(candidate, options))
        quote = self._render_recipe_vfx(quote)
        if quote["state"] != "preview":
            raise ValueError(quote["reason"])
        request_id = self.runs.queue_delivery(key_id, run_id, quote["plan"],
                                              recipe_sprites=quote["recipe_sprites"], prompt=context["request"])
        diagnostics.event("delivery.recipe_queued", key_id=key_id, run_id=run_id, request_id=request_id)
        return {"id": request_id, "name": quote["plan"]["name"], "cost": 0}

    def _search_vfx(self, context):
        return self.vfx.find if context.get("vfx_available") else None

    def _render_recipe_vfx(self, quote):
        if quote["state"] != "preview" or "recipe" not in quote["plan"]:
            return quote
        assets = quote["recipe_sprites"]
        try:
            for rule in quote["plan"]["recipe"]["rules"]:
                for action in rule["actions"]:
                    if action["op"] == "play_vfx":
                        assets[action["id"]] = self.vfx.render(action)
        except ValueError as error:
            return {"state": "declined", "reason": str(error)}
        return quote

    def _resolve_recipe_assets(self, recipe):
        assets = {}
        for rule in recipe["rules"]:
            for action in rule["actions"]:
                entries = [action] if action["op"] in recipes.SPRITE_OPERATIONS else action.get("layers", [])
                for entry in entries:
                    asset_id = self._recipe_asset(entry["search"])
                    if asset_id is None:
                        raise ValueError(f"像素图鉴没有找到造物素材：{entry['search']}。")
                    assets[entry["id"]] = asset_id
        return assets

    def _recipe_asset(self, query):
        words = query.casefold().split()
        if words and words[0] == "ice" and words[-1] in {"orb", "ball", "projectile"}:
            result = self._sprite_id(query)
            return self._sprite_id("ice crystal") if result is None else result
        return self._pet_asset(query)

    def _record_quote(self, key_id, run_id, request_id, prompt, result, remaining):
        reply = {**result, 'remaining': remaining}
        if run_id:
            self.runs.record(key_id, run_id, request_id, prompt, result)
            reply['history'] = self.runs.context(key_id, run_id)
            reply['trials'] = self.runs.trials(key_id, run_id)
        print(json.dumps({'event': 'creator.quote', 'run': run_id[-8:] if run_id else None,
                          'request': request_id[-8:], 'state': result['state'], 'cost': result.get('cost')}), flush=True)
        return reply

    def _run_operation(self, key_id, body):
        operation = body.get('op')
        fields = {'op', 'version', 'run_id'}
        if operation == 'confirm':
            fields.add('request_id')
        if operation == 'trial_result':
            fields.update({'request_id', 'attempt_id', 'cleared', 'collected', 'elapsed_ms'})
        if operation == 'client_state':
            fields.add('state')
        if operation == 'deliveries' and 'context' in body:
            fields.add('context')
        if operation not in ('history', 'confirm', 'trial_result', 'deliveries', 'client_state') or set(body) != fields or body.get('version') != RULES['version']:
            raise ValueError('invalid run operation')
        run_id = validate_run_id(body['run_id'])
        if operation == 'client_state':
            state = body['state']
            flags = ('opened', 'combat', 'locked', 'ending')
            events = ('session_started', 'menu_opened', 'ending_opened', 'ending_closed', 'restart_prompted', 'restart_save_failed')
            if (not isinstance(state, dict) or set(state) != {'event', 'stage', 'x', 'y', *flags}
                    or state['event'] not in events or type(state['stage']) is not int or not 0 <= state['stage'] <= 3
                    or any(type(state[name]) is not bool for name in flags)
                    or any(type(state[name]) is not int or abs(state[name]) > 10000 for name in ('x', 'y'))):
                raise ValueError('invalid client state')
            diagnostics.event('run.client_state', key_id=key_id, run_id=run_id, state=state)
            return {'state': 'client_state_recorded'}
        if operation == 'deliveries':
            context = rewrites.validate_context(body["context"]) if "context" in body else None
            return {'state': 'deliveries', 'deliveries': self.runs.deliveries(key_id, run_id, context)}
        reply = {}
        if operation == 'confirm':
            request_id = validate_run_id(body['request_id'])
            purchase = self.runs.confirm(key_id, run_id, request_id)
            reply['run_revision'] = purchase['run_revision']
            diagnostics.event("run.confirmed", key_id=key_id, run_id=run_id, request_id=request_id)
            print(json.dumps({'event': 'creator.confirm', 'run': run_id[-8:], 'request': request_id[-8:]}), flush=True)
        if operation == 'trial_result':
            self.runs.record_trial(key_id, run_id, validate_run_id(body['request_id']), validate_run_id(body['attempt_id']),
                                   body['cleared'], body['collected'], body['elapsed_ms'])
            diagnostics.event("run.trial", key_id=key_id, **{key: val for key, val in body.items() if key not in ("op", "version")})
            print(json.dumps({'event': 'creator.trial', 'run': run_id[-8:], 'cleared': body['cleared'], 'collected': body['collected']}), flush=True)
        states = {'confirm': 'accepted', 'trial_result': 'trial_recorded', 'history': 'history'}
        return {**reply, 'state': states[operation], 'history': self.runs.context(key_id, run_id),
                'trials': self.runs.trials(key_id, run_id)}

    def _pet_asset(self, query):
        words = re.findall(r"[a-z]+", query.casefold())
        if not words:
            return None
        subject = words[-1]
        tokens = {subject, subject + "s"}
        matches = []
        for match in self.atlas.search(query, limit=20):
            label = match["subject"].casefold()
            subject_words = set(re.findall(r"[a-z]+", label))
            if tokens.intersection(subject_words):
                matches.append((0 if label == query.casefold() else 1 if label in tokens else 2, match["id"]))
        if matches:
            _, sprite_id = min(matches, key=lambda entry: entry[0])
            self.atlas.png(sprite_id)
            return sprite_id
        return None

    def _event_assets(self, spawn):
        if not spawn.get('random'):
            return self._sprite_id(spawn['search'])
        return list(dict.fromkeys(sprite_id for query in rewrites.RULES['event_light']['random_pool']
                                  if (sprite_id := self._sprite_id(query)) is not None))

    def _sprite_id(self, query):
        matches = self.atlas.search(query, limit=1)
        if not matches:
            return None
        sprite_id = matches[0]['id']
        self.atlas.png(sprite_id)
        return sprite_id


def deliver_challenge(store: RunStore, gateway: Gateway, key_id: int, run_id: str, prompt: str) -> dict:
    run_id = validate_run_id(run_id)
    if not any(target['run_id'] == run_id for target in store.delivery_targets(key_id)):
        raise AccessError(404, 'delivery_target_missing', 'No active delivery inbox for this key and run')
    context = {
        'request': plain_text(prompt, 420),
        'scene': 'The creator is preparing a new challenge for this save.',
        'delivery': True,
        'rewrite_context': rewrites.validate_context({
            'opened': True, 'owned': {}, 'challenge_content': True, 'interactive_trials': True,
            'combat_trials': True, 'linked_trials': True, 'bridge_devices': True, 'wall_trials': True, 'map_patches': True,
        }),
        'history': store.context(key_id, run_id),
        'recent_trials': store.trials(key_id, run_id),
    }
    diagnostics.event("delivery.model_input", key_id=key_id, run_id=run_id, model=getattr(gateway, "model", None), context=context)
    plan = gateway.propose(context)
    if plan.get('kind') == 'unsupported':
        raise ValueError(plan['reason'])
    if (plan.get('kind') != 'rewrite' or 'challenge' not in plan
            or plan['light'] or plan['stats'] or plan['buffs'] or plan.get('spawns') or plan.get('entity') or plan.get('diy')):
        raise ValueError('A delivery must contain one playable challenge without player upgrades')
    plan = rewrites.validate_for_client(plan, context['rewrite_context'])
    request_id = store.queue_delivery(key_id, run_id, plan)
    diagnostics.event("delivery.queued", key_id=key_id, run_id=run_id, request_id=request_id, plan=plan)
    return {'id': request_id, 'name': plan['challenge']['name']}
