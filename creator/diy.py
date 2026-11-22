"""Validation and pricing for the event-action rules supported by the game."""

import json
import re
from pathlib import Path

from .lighting import integer, plain_text

SCHEMA = json.loads((Path(__file__).resolve().parents[1] / "game/rules/diy.json").read_text())


def validate(patch):
    if not isinstance(patch, dict) or set(patch) != {"version", "rules"}:
        raise ValueError("invalid DIY patch")
    integer(patch["version"], SCHEMA["version"], SCHEMA["version"])
    rules = patch["rules"]
    if not isinstance(rules, list) or not 1 <= len(rules) <= SCHEMA["max_rules"]:
        raise ValueError("invalid number of DIY rules")
    checked = []
    for rule in rules:
        if not isinstance(rule, dict) or set(rule) != {"event", "condition", "cooldown_ms", "actions"}:
            raise ValueError("invalid DIY event rule")
        if rule["event"] not in SCHEMA["events"] or rule["condition"] not in SCHEMA["conditions"]:
            raise ValueError("invalid DIY event or condition")
        integer(rule["cooldown_ms"], *SCHEMA["cooldown_ms"])
        actions = rule["actions"]
        if not isinstance(actions, list) or not 1 <= len(actions) <= SCHEMA["max_actions"]:
            raise ValueError("invalid number of DIY actions")
        handles = {}
        animated = set()
        for action in actions:
            validate_action(action, handles, animated, rule["cooldown_ms"])
        checked.append(rule)
    return {"version": SCHEMA["version"], "rules": checked}


def validate_action(action, handles, animated, cooldown):
    if not isinstance(action, dict) or not isinstance(action.get("op"), str) or action["op"] not in SCHEMA["operations"]:
        raise ValueError("unsupported DIY action")
    fields = SCHEMA["operations"][action["op"]]["fields"]
    if set(action) != {"op", *fields}:
        raise ValueError("invalid DIY action fields")
    for field, rule in fields.items():
        value = action[field]
        kind, *bounds = rule
        if kind == "int":
            integer(value, *bounds)
        elif kind == "enum":
            if value not in bounds:
                raise ValueError("invalid DIY option")
        elif kind == "search":
            text = plain_text(value, 80)
            if not re.fullmatch(r"[a-zA-Z0-9 '-]+", text) or not re.search(r"[a-zA-Z]", text):
                raise ValueError("invalid DIY atlas query")
        elif kind in ("handle", "reference"):
            if not isinstance(value, str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,15}", value):
                raise ValueError("invalid DIY action reference")
        elif not isinstance(value, str) or not re.fullmatch(r"#[A-Fa-f0-9]{6}", value):
            raise ValueError("invalid DIY color")
    if action["op"] == "spawn":
        if action["id"] in handles:
            raise ValueError("duplicate DIY spawn id")
        handles[action["id"]] = action["duration_ms"]
    elif action["op"] == "scale_over_time":
        target = action["target"]
        if target not in handles or target in animated or action["duration_ms"] >= handles[target]:
            raise ValueError("invalid DIY scale target or duration")
        animated.add(target)
    elif action["op"] == "player_buff" and cooldown < action["duration_ms"] * 4:
        raise ValueError("DIY buff cooldown must be at least four times its duration")


def cost(patch):
    total = 0
    for rule in patch["rules"]:
        for action in rule["actions"]:
            total += SCHEMA["operations"][action["op"]]["cost"]
            if action["op"] == "spawn":
                total += (action["radius"] + 15) // 16 + (action["duration_ms"] - 1) // 1000
            elif action["op"] == "scale_over_time":
                total += max(0, action["end_pct"] - 100 + 49) // 50
            elif action["op"] == "player_buff":
                total += action["strength"] + (action["duration_ms"] - 1) // 500
    return total


def downgrade(patch):
    for rule in patch["rules"]:
        for action in rule["actions"]:
            if action["op"] == "spawn" and action["radius"] > 0:
                action["radius"] = min(16, action["radius"])
            elif action["op"] == "scale_over_time" and action["end_pct"] > action["start_pct"]:
                action["end_pct"] = min(action["end_pct"], max(125, action["start_pct"] + 1))
            elif action["op"] == "player_buff":
                action["strength"] = 1
                action["duration_ms"] = 250


def can_open(patch):
    return any(rule["event"] in ("attack", "jump", "dash") and
               any(action["op"] == "spawn" and action["radius"] > 0 for action in rule["actions"])
               for rule in patch["rules"])
