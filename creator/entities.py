"""Shared, versioned component manifest for persistent summoned entities."""

import json
import re
from pathlib import Path

from .lighting import integer, plain_text

SCHEMA = json.loads((Path(__file__).resolve().parents[1] / "game/rules/entities.json").read_text())


BUILTIN_APPEARANCES = frozenset(("angel", "drone", "wisp"))


def validate(entity, allow_pet_skins=False):
    if not isinstance(entity, dict):
        raise ValueError("invalid entity fields")
    fields = {"version", "name", "appearance", "components"}
    if allow_pet_skins and entity.get("appearance") == "atlas":
        fields.add("search")
    if set(entity) != fields:
        raise ValueError("invalid entity fields")
    version = integer(entity["version"], SCHEMA["version"], SCHEMA["version"])
    name = plain_text(entity["name"], 40)
    appearance = entity["appearance"]
    allowed = SCHEMA["appearances"] if allow_pet_skins else BUILTIN_APPEARANCES
    if not isinstance(appearance, str) or appearance not in allowed:
        raise ValueError("unknown entity appearance")
    components = entity["components"]
    if not isinstance(components, dict) or not components or set(components) - SCHEMA["components"].keys():
        raise ValueError("invalid entity components")
    checked = {}
    for name_id, values in components.items():
        config = SCHEMA["components"][name_id]
        fields = config["fields"]
        if not isinstance(values, dict) or values.keys() != fields.keys():
            raise ValueError(f"invalid {name_id} parameters")
        if config.get("requires", name_id) not in components:
            raise ValueError(f"{name_id} requires {config['requires']}")
        checked[name_id] = {}
        for field, rule in fields.items():
            value = values[field]
            if rule["type"] == "color":
                if not isinstance(value, str) or re.fullmatch(r"#[0-9A-Fa-f]{6}", value) is None:
                    raise ValueError("invalid entity color")
                checked[name_id][field] = value.lower()
            else:
                checked[name_id][field] = integer(value, rule["min"], rule["max"])
    result = {"version": version, "name": name, "appearance": appearance, "components": checked}
    if appearance == "atlas":
        search = plain_text(entity["search"], 80)
        if not re.fullmatch(r"[a-zA-Z0-9 '-]+", search) or not re.search(r"[a-zA-Z]", search):
            raise ValueError("invalid entity asset search")
        result["search"] = search
    return result


def cost(entity):
    price = SCHEMA["base_cost"]
    for name, values in entity["components"].items():
        config = SCHEMA["components"][name]
        price += config["base_cost"]
        for field, rule in config["fields"].items():
            if rule["type"] == "int":
                difference = rule["max"] - values[field] if rule.get("lower_is_stronger") else values[field] - rule["min"]
                price += (difference + rule["step"] - 1) // rule["step"] * rule["unit_cost"]
    return price


def downgrade(entity):
    """Keep the requested components and appearance, reducing their power to fit."""
    for name, values in entity["components"].items():
        for field, rule in SCHEMA["components"][name]["fields"].items():
            if rule["type"] == "int":
                values[field] = rule["max"] if rule.get("lower_is_stronger") else rule["min"]
