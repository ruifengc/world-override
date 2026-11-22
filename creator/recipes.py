"""Validate and price the shared gameplay recipe catalog."""

import json
import re
from pathlib import Path

from .lighting import integer

SCHEMA = json.loads((Path(__file__).resolve().parents[1] / "game/rules/recipes.json").read_text())
DEFAULT = SCHEMA["default"]
NATIVE = {action["op"] for action in DEFAULT["rules"][0]["actions"]}
GRAPH = SCHEMA["effect_graph"]
BUFFS = GRAPH["buff_rules"]
BUFF_EVENTS = {event: "apply_buff" for event in BUFFS["lifecycle"]}
BUFF_OPERATIONS = {"apply_buff", "damage_target"}
SOURCE_OPERATIONS = {"projectile_hit": "projectile", "pickup": "spawn_pickup", "field_tick": "spawn_field", **BUFF_EVENTS}
DIRECT_ENEMY_EVENTS = {"hit", "projectile_hit"}
SPRITE_OPERATIONS = {"projectile", "spawn_pickup"}
AREA_OPERATIONS = {"spawn_field", "area_damage"}


def validate(recipe, allow_graph=False, allow_area=False, allow_visual=False, allow_vfx=False, allow_buffs=False):
    if not isinstance(recipe, dict) or set(recipe) != {"version", "id", "rules"}:
        raise ValueError("recipe requires version, id and rules")
    version = integer(recipe["version"], SCHEMA["version"], GRAPH["version"] if allow_graph else SCHEMA["version"])
    graph = version == GRAPH["version"]
    if not isinstance(recipe["id"], str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,23}", recipe["id"]):
        raise ValueError("recipe id must be a stable lowercase identifier")
    builtin = recipe["id"] == DEFAULT["id"]
    rules = recipe["rules"]
    if not isinstance(rules, list) or not 1 <= len(rules) <= (1 if builtin else GRAPH["max_rules"] if graph else 4):
        raise ValueError("invalid recipe rule count")
    emitted, referenced, layer_ids, vfx_ids = {}, {}, set(), set()
    enemy_actions = []
    events = SCHEMA["events"] + (GRAPH["events"] if graph else [])
    if graph and allow_buffs:
        events += BUFFS["events"] + BUFFS["lifecycle"]
    for index, rule in enumerate(rules):
        event = rule.get("event") if isinstance(rule, dict) else None
        fields = {"event", "cooldown_ms", "actions"}
        sourced = isinstance(event, str) and event in SOURCE_OPERATIONS
        if sourced:
            fields.add("source")
        if graph and allow_buffs and isinstance(rule, dict) and "condition" in rule:
            if rule["condition"] not in BUFFS["conditions"] or event in ("install", "guard_confirmed"):
                raise ValueError("invalid recipe condition")
            fields.add("condition")
        if (event not in events or set(rule) != fields or (event == "guard_confirmed") != builtin
                or (event == "field_tick" and not allow_area)):
            raise ValueError("invalid recipe event or fields")
        if builtin or sourced or event == "install":
            timer = (0, 0)
        else:
            timer = GRAPH["timer_ms"] if graph else (900, 6000)
        integer(rule["cooldown_ms"], *timer)
        actions = rule["actions"]
        if not isinstance(actions, list) or not 1 <= len(actions) <= (len(NATIVE) if builtin else GRAPH["max_actions"] if graph else 3):
            raise ValueError("invalid recipe action count")
        for action in actions:
            validate_action(action, graph)
            op = action["op"]
            if "layers" in action:
                if not allow_visual or op != "spawn_field":
                    raise ValueError("client does not support these visual layers")
                layers = action["layers"]
                config = GRAPH["visual_layers"]
                if not isinstance(layers, list) or not 1 <= len(layers) <= config["max_layers"]:
                    raise ValueError("invalid number of visual layers")
                for layer in layers:
                    if not isinstance(layer, dict) or set(layer) != config["fields"].keys():
                        raise ValueError("invalid visual layer fields")
                    validate_fields(layer, config["fields"])
                    if layer["id"] in layer_ids:
                        raise ValueError("visual layer ids must be unique")
                    layer_ids.add(layer["id"])
            if op in BUFF_OPERATIONS and not allow_buffs:
                raise ValueError("client does not support chained buffs")
            if op == "apply_buff":
                if action["target"] == "area" and event != "field_tick":
                    raise ValueError("area buffs require a field_tick")
                if (action["effect"] not in BUFFS["targets"][action["target"]]
                        or action["every_ms"] and not BUFFS["minimum_tick_ms"] <= action["every_ms"] < action["ms"]):
                    raise ValueError("invalid buff target, effect or tick interval")
            if op == "damage_target" or (op == "apply_buff" and action["target"] == "enemy"):
                enemy_actions.append(rule)
            if op == "play_vfx":
                if not allow_vfx or action["id"] in vfx_ids or len(vfx_ids) >= GRAPH["max_vfx"]:
                    raise ValueError("invalid or unsupported PixelFX action")
                vfx_ids.add(action["id"])
            if (op in NATIVE) != builtin:
                raise ValueError("guard operations belong to the perfect_parry recipe")
            if op in AREA_OPERATIONS and not allow_area:
                raise ValueError("client does not support area effects")
            if event == "install" and op not in ("spawn_pickup", "spawn_field"):
                raise ValueError("install creates persistent objects; attach their effects to an object event")
            if op == "area_damage" and event != "field_tick":
                raise ValueError("area damage requires a field_tick with a radius")
            if not graph and op == "projectile" and sourced:
                raise ValueError("legacy projectile rules cannot spawn from a projectile hit")
            if op in SOURCE_OPERATIONS.values():
                if action["id"] in emitted:
                    raise ValueError("recipe object IDs must be unique")
                emitted[action["id"]] = (action, index)
            if op in ("spawn_pickup", "spawn_field") and (action["ms"] == 0) != (event == "install"):
                raise ValueError("a persistent object must be installed; event-spawned objects have a lifetime")
            if op == "status" and action["effect"] == "slow" and event != "projectile_hit":
                raise ValueError("slow requires a projectile hit with an enemy target")
        if builtin and (len(actions) != len(NATIVE) or {action["op"] for action in actions} != NATIVE):
            raise ValueError("perfect_parry requires its complete set of guard operations")
        if sourced:
            source = rule["source"]
            if not isinstance(source, str) or (event, source) in referenced:
                raise ValueError("invalid or repeated object source")
            referenced[(event, source)] = index
    if layer_ids.intersection(emitted) or vfx_ids.intersection(emitted.keys() | layer_ids):
        raise ValueError("visual layer IDs may not shadow object IDs")
    parents = {}
    for (event, source), index in referenced.items():
        action, producer = emitted.get(source, ({}, None))
        if action.get("op") != SOURCE_OPERATIONS[event]:
            label = {"projectile_hit": "projectile", "pickup": "pickup", "field_tick": "field"}.get(event, "buff")
            raise ValueError(f"{event}.source must name a {label} in this recipe")
        if event == "buff_tick" and action["every_ms"] == 0:
            raise ValueError("buff_tick requires a positive every_ms")
        parents[index] = producer
    for rule in enemy_actions:
        if rule["event"] not in DIRECT_ENEMY_EVENTS and not (
                rule["event"] in BUFF_EVENTS and emitted[rule["source"]][0]["target"] in ("enemy", "area")):
            raise ValueError("enemy actions require a hit or an enemy buff target")
    for index in parents:
        visited = set()
        while index in parents:
            if index in visited:
                raise ValueError("recipe object events cannot form a cycle")
            visited.add(index)
            index = parents[index]
    return recipe


def validate_action(action, graph):
    if not isinstance(action, dict) or not isinstance(action.get("op"), str):
        raise ValueError("unknown recipe operation")
    definitions = SCHEMA["operations"] | (GRAPH["operations"] if graph else {})
    if action["op"] not in definitions:
        raise ValueError("unknown recipe operation")
    spec = definitions[action["op"]]["fields"]
    optional = {"layers"} if action["op"] == "spawn_field" and "layers" in action else set()
    if set(action) != {"op", *spec} | optional:
        raise ValueError(f"invalid fields for {action['op']}")
    validate_fields(action, spec)


def validate_fields(action, spec):
    for field, bounds in spec.items():
        value = action[field]
        if isinstance(bounds, list) and isinstance(bounds[0], int):
            integer(value, *bounds)
        elif isinstance(bounds, list):
            if value not in bounds:
                raise ValueError(f"invalid {field}")
        else:
            pattern = {"id": r"[a-z][a-z0-9_]{0,23}", "search": r"[A-Za-z0-9 '-]{1,80}",
                       "color": r"#[0-9a-fA-F]{6}"}[bounds]
            if not isinstance(value, str) or not re.fullmatch(pattern, value) or not value.strip():
                raise ValueError(f"invalid {bounds}")


def _producers(rules):
    return {action["id"]: (rule, action) for rule in rules for action in rule["actions"]
            if action["op"] in SOURCE_OPERATIONS.values()}


def _periods(rules):
    producers = _producers(rules)
    for rule in rules:
        while "source" in rule and rule["event"] not in {"field_tick", "buff_tick"}:
            rule = producers[rule["source"]][0]
        yield producers[rule["source"]][1]["every_ms"] if rule["event"] in {"field_tick", "buff_tick"} else rule["cooldown_ms"]


def can_open(recipe):
    return any(rule["event"] == "install"
               and any(action["op"] == "spawn_field" and action["light_radius"] > 0 for action in rule["actions"])
               for rule in recipe["rules"])


def cost(recipe):
    total = 0
    pricing = GRAPH["pricing"]
    producers = _producers(recipe["rules"])
    definitions = SCHEMA["operations"] | GRAPH["operations"]
    for rule, period in zip(recipe["rules"], _periods(recipe["rules"])):
        for action in rule["actions"]:
            op = action["op"]
            total += definitions[op]["cost"]
            if op == "status":
                total += action["strength"] + (action["ms"] - 1) // 500
            elif op == "apply_buff":
                step = BUFFS["pricing"]["duration_step"]
                total += action["strength"] * ((action["ms"] + step - 1) // step)
                if period:
                    weight = BUFFS["pricing"]["uptime_weight"] * (2 if action["effect"] == "invulnerable" else 1)
                    total += (min(action["ms"], period) * weight + period - 1) // period
            elif op == "damage_target":
                total += (action["damage_milli"] + 249) // 250
                if period:
                    total += (action["damage_milli"] * pricing["area_rate"] + period - 1) // period
            elif op == "absorb_damage":
                points = action["points"]
                total += points * pricing["shield_per_point"]
                if period:
                    total += (points * pricing["shield_rate_ms"] + period - 1) // period
                    total += (min(action["ms"], period) * pricing["shield_uptime"] + period - 1) // period
            elif op == "spawn_field":
                total += len(action.get("layers", [])) * GRAPH["visual_layers"]["cost"]
                step = pricing["field_radius_step"]
                total += (action["radius"] + step - 1) // step + (action["light_radius"] + step - 1) // step
                if action["ms"] == 0:
                    total += pricing["field_permanent"]
            elif op == "area_damage":
                radius = producers[rule["source"]][1]["radius"]
                damage = action["damage_milli"]
                step = pricing["area_strength_step"]
                area = pricing["area_size_step"]
                total += (damage * pricing["area_rate"] + period - 1) // period
                total += (damage + step - 1) // step + (radius * radius + area - 1) // area
            elif op == "modify_health":
                amount = action["amount"]
                total += amount * pricing["health_per_point"]
                if period:
                    total += (amount * pricing["healing_rate_ms"] + period - 1) // period
    return total


def fit_effect_strength(recipe, available, operation, field, minimum):
    """Reduce a numeric effect while preserving its triggers and targets."""
    before = cost(recipe)
    if before <= available:
        return False
    changed = False
    for rule, period in zip(recipe["rules"], _periods(recipe["rules"])):
        if not period:
            continue
        for action in rule["actions"]:
            if action["op"] != operation or cost(recipe) <= available:
                continue
            original = action[field]
            low, high = minimum, original
            while low < high:
                trial = (low + high + 1) // 2
                action[field] = trial
                if cost(recipe) <= available:
                    low = trial
                else:
                    high = trial - 1
            action[field] = low
            changed |= action[field] != original
    return changed


def fit_shield_duration(recipe, available):
    return fit_effect_strength(recipe, available, "absorb_damage", "ms", GRAPH["timer_ms"][0])
