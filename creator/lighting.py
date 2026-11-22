"""Interpret model output as a bounded lighting plan."""
import json
import re
from pathlib import Path

RULES = json.loads(
    (Path(__file__).resolve().parents[1] / "game/rules/lighting.json").read_text()
)
MODES = RULES["modes"]
RADIUS_MIN = RULES["radius_min"]
RADIUS_MAX = RULES["radius_max"]
DURATION_MIN = RULES["duration_min"]
DURATION_MAX = RULES["duration_max"]
LIGHT_FIELDS = {"kind", "name", "search", "mode", "radius", "idle_radius", "color", "duration"}


def integer(value, low, high):
    if type(value) is not int or not low <= value <= high:
        raise ValueError("invalid lighting parameter")
    return value


def plain_text(value, limit):
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= limit:
        raise ValueError("invalid lighting description")
    cleaned = " ".join(value.split())
    if any(ord(character) < 32 for character in cleaned):
        raise ValueError("invalid lighting description")
    return cleaned


def validate(candidate, allow_screen=False):
    if not isinstance(candidate, dict):
        raise ValueError("expected a structured proposal")
    if candidate.get("kind") == "unsupported" and set(candidate) == {"kind", "reason"}:
        return {"kind": "unsupported", "reason": plain_text(candidate["reason"], 160)}
    screen = allow_screen and candidate.get("mode") == "screen"
    if set(candidate) != (LIGHT_FIELDS | {"position"} if screen else LIGHT_FIELDS) or candidate.get("kind") != "light":
        raise ValueError("unsupported proposal fields")

    mode = candidate["mode"]
    color = candidate["color"]
    if not isinstance(mode, str) or (mode not in MODES and not screen):
        raise ValueError("unsupported lighting mode")
    if not isinstance(color, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", color):
        raise ValueError("invalid light color")
    radius = integer(candidate["radius"], RADIUS_MIN, RADIUS_MAX)
    idle_radius = integer(candidate["idle_radius"], radius, RADIUS_MAX)
    duration = candidate["duration"]
    if type(duration) is not int or (duration != 0 and not DURATION_MIN <= duration <= DURATION_MAX):
        raise ValueError("invalid light duration")
    search = plain_text(candidate["search"], 80)
    if not re.fullmatch(r"[a-zA-Z0-9 '-]+", search):
        raise ValueError("invalid asset search")
    result = {
        "kind": "light",
        "name": plain_text(candidate["name"], 48),
        "search": search,
        "mode": mode,
        "radius": radius,
        "idle_radius": idle_radius,
        "color": color.lower(),
        "duration": duration,
    }
    if screen:
        position = candidate["position"]
        if not isinstance(position, dict) or set(position) != {"x_pct", "y_pct"}:
            raise ValueError("invalid screen light position")
        if idle_radius != radius:
            raise ValueError("screen light radius must be constant")
        limits = RULES["screen"]
        result["position"] = {field: integer(position[field], limits["position_min"], limits["position_max"])
                              for field in ("x_pct", "y_pct")}
    return result


def opens_gate(plan):
    return plan is not None and plan["mode"] != "screen"


def cost(plan):
    radius_step = RULES["radius_per_point"]
    reach = (plan["idle_radius"] - RADIUS_MIN + radius_step - 1) // radius_step
    seconds_step = RULES["seconds_per_point"]
    duration = plan["duration"]
    lifespan = RULES["permanent_cost"] if duration == 0 else (duration - 1) // seconds_step
    base = RULES["screen"]["cost"] if plan["mode"] == "screen" else MODES[plan["mode"]]
    return base + reach + lifespan


def fit_budget(plan, balance):
    """Preserve the attachment and visual identity when reducing a plan."""
    changes = []
    choice = dict(plan)
    if cost(choice) <= balance:
        return choice, changes

    while cost(choice) > balance and choice["idle_radius"] > RADIUS_MIN:
        choice["idle_radius"] -= 1
        choice["radius"] = min(choice["radius"], choice["idle_radius"])

    if cost(choice) > balance:
        choice["duration"] = DURATION_MIN
    if cost(choice) > balance:
        return None, changes
    if choice["idle_radius"] != plan["idle_radius"]:
        changes.append("缩小照明范围")
    if choice["duration"] != plan["duration"]:
        changes.append("缩短持续时间")
    return choice, changes
