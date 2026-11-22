"""Versioned maps join explorable terrain and existing challenge rooms."""
import json
import random
import re
from pathlib import Path

from .lighting import integer, plain_text

RULES = json.loads((Path(__file__).resolve().parents[1] / "game/rules/maps.json").read_text())


def expansion_draft(request_id, previous_theme=None):
    """Sample platform geometry once per request, before pricing and persistence."""
    rng = random.Random(request_id)
    themes = [theme for theme in RULES["themes"] if theme != previous_theme]
    theme = rng.choice(themes)
    pattern = rng.choice(("stepped ascent", "descending terraces", "alternating elevations", "wide plazas and short ledges"))
    routes = []
    for room in range(RULES["max_rooms"]):
        height = 0
        segments = []
        ascent = pattern == "stepped ascent"
        descent = pattern == "descending terraces"
        plazas = pattern == "wide plazas and short ledges"
        for step in range(rng.randint(3, 5)):
            high = (step + room) % 2 == 0
            if ascent:
                rise = rng.randint(10, 19)
            elif descent:
                rise = rng.randint(-15, -7)
            elif plazas:
                rise = rng.randint(-4, 4)
            else:
                rise = rng.randint(12, 21) if high else rng.randint(-16, -10)
            minimum, maximum = RULES["cumulative_rise"]
            rise = max(minimum - height, min(maximum - height, rise))
            if rise >= 15:
                gap = rng.randint(10, 27)
            elif plazas and high:
                gap = rng.randint(0, 9)
            else:
                gap = rng.randint(21, 40)
            width = rng.randint(112, 144) if plazas and high else rng.randint(56, 92)
            segments.append({"gap": gap, "rise": rise, "width": width})
            height += rise
        routes.append(segments)
    return {"theme": theme, "pattern": pattern, "routes": routes}


def materialize(candidate, draft):
    """Expand the model's generated route marker into the normal saved map format."""
    if not draft or not isinstance(candidate, dict) or candidate.get("kind") != "rewrite":
        return candidate
    challenge = candidate.get("challenge")
    if not isinstance(challenge, dict) or "environment" not in challenge:
        return candidate
    stages = challenge.get("stages")
    if not isinstance(stages, list) or len(stages) > RULES["max_rooms"]:
        return candidate
    rooms = [
        {**room, "route": draft["routes"][index]}
        if isinstance(room, dict) and room.get("route") == "generated" else room
        for index, room in enumerate(stages)
    ]
    return {**candidate, "challenge": {**challenge, "stages": rooms}}


def validate(map_spec, check_trial):
    if set(map_spec) != {"name", "environment", "stages"}:
        raise ValueError("invalid map fields")
    name = plain_text(map_spec["name"], 40)
    env = map_spec["environment"]
    if not isinstance(env, dict) or set(env) != {"version", "theme", "weather", "accent"}:
        raise ValueError("invalid map environment")
    integer(env["version"], RULES["version"], RULES["version"])
    if env["theme"] not in RULES["themes"] or env["weather"] not in RULES["weather"]:
        raise ValueError("unknown map theme or weather")
    if not isinstance(env["accent"], str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", env["accent"]):
        raise ValueError("invalid map accent")
    stages = map_spec["stages"]
    if not isinstance(stages, list) or not 1 <= len(stages) <= RULES["max_rooms"]:
        raise ValueError("invalid map room count")
    rooms = []
    for room in stages:
        if not isinstance(room, dict):
            raise ValueError("invalid map room")
        rooms.append(validate_route(room) if "route" in room else check_trial(room))
    return {"name": name, "environment": {**env, "accent": env["accent"].lower()}, "stages": rooms}


def validate_route(room):
    if set(room) != {"name", "route"}:
        raise ValueError("invalid exploration room fields")
    route = room["route"]
    if not isinstance(route, list) or not RULES["min_segments"] <= len(route) <= RULES["max_segments"]:
        raise ValueError("invalid exploration route length")
    height = 0
    steps = []
    for segment in route:
        if not isinstance(segment, dict) or set(segment) != {"gap", "rise", "width"}:
            raise ValueError("invalid exploration segment")
        step = {field: integer(segment[field], *RULES[field]) for field in ("gap", "rise", "width")}
        height += step["rise"]
        if not RULES["cumulative_rise"][0] <= height <= RULES["cumulative_rise"][1]:
            raise ValueError("exploration terrain height out of bounds")
        steps.append(step)
    return {"name": plain_text(room["name"], 40), "route": steps}


def cost(spec, trial_cost):
    return RULES["base_cost"] + sum(
        RULES["room_cost"] + RULES["segment_cost"] * len(room["route"]) if "route" in room else trial_cost(room)
        for room in spec["stages"]
    )
