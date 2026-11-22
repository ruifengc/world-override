"""Validate requests and client snapshots before they enter the game backend."""

import re

from . import diy, entities, maps, recipes, rewrites
from .lighting import RULES, cost, plain_text, validate


PLAYER_FIELDS = {
    "stage": (0, 3), "hp_milli": (0, 8000), "max_health": (4, 8), "speed_pct": (100, 220),
    "gravity_pct": (55, 100), "jump_pct": (100, 177), "air_jumps": (0, rewrites.STATS["air_jump"]["max"]),
    "damage_reduction_pct": (0, 64), "blade_damage": (1, 5), "blade_reach": (38, 62),
    "dash_invulnerable_ms": (0, 1000),
}


def player_snapshot(value, options):
    fields = {"attributes", "active_buffs", "lights", "spawns", "buffs"}
    if not isinstance(value, dict) or not fields <= value.keys() or value.keys() - fields - {"entity", "diy", "recipes", "world_maps", "running_recipe_buffs"}:
        raise ValueError("invalid player snapshot")
    attrs = value["attributes"]
    if not isinstance(attrs, dict) or set(attrs) != PLAYER_FIELDS.keys():
        raise ValueError("invalid player attributes")
    for name, (low, high) in PLAYER_FIELDS.items():
        if type(attrs[name]) is not int or not low <= attrs[name] <= high:
            raise ValueError(f"invalid player attribute {name}")
    if attrs["air_jumps"] > rewrites.stats_for_client(options)["air_jump"]["max"]:
        raise ValueError("unsupported air jump count")
    if attrs["hp_milli"] > attrs["max_health"] * 1000:
        raise ValueError("player health exceeds maximum")
    active_effects = ("haste", "slow", "invulnerable", "jump") if options["recipes"] else ("haste", "slow", "invulnerable")
    for name, limit in (("active_buffs", len(active_effects)), ("lights", 6), ("spawns", 12), ("buffs", 12)):
        if not isinstance(value[name], list) or len(value[name]) > limit:
            raise ValueError(f"invalid player snapshot list {name}")
    active = []
    for buff in value["active_buffs"]:
        if (not isinstance(buff, dict) or set(buff) != {"effect", "strength", "remaining_ms"}
                or buff["effect"] not in active_effects
                or type(buff["strength"]) is not int or not 1 <= buff["strength"] <= 3
                or type(buff["remaining_ms"]) is not int or not 1 <= buff["remaining_ms"] <= 4000):
            raise ValueError("invalid active player buff")
        active.append(buff)
    lights = [validate(light, options["screen_lights"]) for light in value["lights"]]
    if any(light["kind"] != "light" for light in lights):
        raise ValueError("invalid applied light")
    spawns = [rewrites.validate_spawn(spawn, options["spawn_modes"], options["combat_spawns"],
                                     options["impact_spawns"], options["terrain_spawns"]) for spawn in value["spawns"]]
    buffs = []
    for buff in value["buffs"]:
        candidate = {"kind": "rewrite", "name": "Player buff", "light": None, "stats": [], "buffs": [buff]}
        buffs.extend(rewrites.validate(candidate)["buffs"])
    snapshot = {"attributes": attrs, "active_buffs": active, "lights": lights, "spawns": spawns, "buffs": buffs}
    if "running_recipe_buffs" in value:
        active_recipes = value["running_recipe_buffs"]
        if not options["recipe_buffs"] or not isinstance(active_recipes, list) or len(active_recipes) > 12:
            raise ValueError("unsupported running buffs")
        for buff in active_recipes:
            if (not isinstance(buff, dict) or set(buff) != {"id", "effect", "strength", "remaining_ms"}
                    or not isinstance(buff["id"], str) or not re.fullmatch(r"[a-z][a-z0-9_]{0,23}", buff["id"])
                    or buff["effect"] not in recipes.BUFFS["targets"]["player"]
                    or type(buff["strength"]) is not int or not 1 <= buff["strength"] <= 3
                    or type(buff["remaining_ms"]) is not int or not 1 <= buff["remaining_ms"] <= 600000):
                raise ValueError("invalid running buff")
        snapshot["running_recipe_buffs"] = active_recipes
    if "entity" in value:
        if not options["entity_patches"]:
            raise ValueError("unsupported entity snapshot")
        snapshot["entity"] = entities.validate(value["entity"], options["pet_skins"])
    if "diy" in value:
        patches = value["diy"]
        if not options["diy_patches"] or not isinstance(patches, list) or len(patches) > 4:
            raise ValueError("unsupported DIY snapshot")
        snapshot["diy"] = [diy.validate(patch) for patch in patches]
    if "recipes" in value:
        active = value["recipes"]
        if not options["recipes"] or not isinstance(active, list) or not 1 <= len(active) <= recipes.SCHEMA["max_active"] + 1:
            raise ValueError("invalid active recipes")
        checked = [recipes.validate(recipe, options['recipe_effect_graph'], options['recipe_area_fields'], options['recipe_visual_layers'], options['recipe_vfx'], options['recipe_buffs']) for recipe in active]
        ids = {recipe["id"] for recipe in checked}
        if len(ids) != len(checked) or recipes.DEFAULT["id"] not in ids:
            raise ValueError("inconsistent active recipe IDs")
        snapshot["recipes"] = checked
    if "world_maps" in value:
        extensions = value["world_maps"]
        if not options["world_maps"] or not isinstance(extensions, list) or len(extensions) > 6:
            raise ValueError("invalid world expansion summary")
        for entry in extensions:
            if (not isinstance(entry, dict) or set(entry) != {"name", "theme", "rooms", "completed"}
                    or entry["theme"] not in maps.RULES["themes"] or type(entry["rooms"]) is not int
                    or not 1 <= entry["rooms"] <= maps.RULES["max_rooms"] or type(entry["completed"]) is not int
                    or not 0 <= entry["completed"] <= entry["rooms"]):
                raise ValueError("invalid expansion in world summary")
            plain_text(entry["name"], 40)
        snapshot["world_maps"] = extensions
    return snapshot


def request_context(body):
    fields = {"version", "request_id", "prompt", "balance", "previous", "context", "run_id", "player"}
    if not isinstance(body, dict) or set(body) - fields:
        raise ValueError("invalid request fields")
    if type(body.get("version")) is not int or body["version"] != RULES["version"]:
        raise ValueError("unsupported contract version")
    request_id = body.get("request_id")
    if not isinstance(request_id, str) or not re.fullmatch(r"[a-f0-9]{32}", request_id):
        raise ValueError("invalid request ID")
    balance = body.get("balance")
    if type(balance) is not int or not 0 <= balance <= 100_000:
        raise ValueError("invalid quoted balance")
    expanded = "context" in body
    rewrite_context = rewrites.validate_context(body["context"]) if expanded else None
    previous = body.get("previous")
    if previous is not None:
        previous = rewrites.validate_for_client(previous, rewrite_context) if expanded else validate(previous)
        if previous["kind"] not in (("light", "rewrite") if expanded else ("light",)):
            raise ValueError("invalid previous proposal")
    model_context = {
        "scene": "The avatar is between fights in the lockdown district." if expanded and rewrite_context['opened'] else "Dark maintenance conduit. Any reachable light can open the first gate.",
        "request": plain_text(body.get("prompt"), 420),
        "balance": balance,
        "previous": previous,
        "previous_cost": (rewrites.cost(previous) if expanded else cost(previous)) if previous else None,
    }
    if expanded:
        model_context["rewrite_context"] = rewrite_context
    if "player" in body:
        if not expanded or "run_id" not in body:
            raise ValueError("player snapshot requires a run and capabilities")
        model_context["player"] = player_snapshot(body["player"], rewrite_context)
    return request_id, model_context
