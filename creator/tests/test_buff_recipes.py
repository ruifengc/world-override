from copy import deepcopy
import unittest

from creator import recipes


def buff(id_, target, effect, ms=1800, every_ms=0, strength=1):
    return {"op": "apply_buff", "id": id_, "target": target, "effect": effect,
            "strength": strength, "ms": ms, "every_ms": every_ms}


def rule(event, actions, source=None, cooldown=0, condition=None):
    result = {"event": event, "actions": actions, "cooldown_ms": cooldown}
    if source:
        result["source"] = source
    if condition:
        result["condition"] = condition
    return result


class BuffRecipeTests(unittest.TestCase):
    def test_a_buff_can_have_application_tick_and_expiry_bindings(self):
        recipe = {"id": "frost_chain", "version": 2, "rules": [
            rule("hit", [buff("cold", "enemy", "slow", every_ms=500)], cooldown=900, condition="grounded"),
            rule("buff_applied", [buff("stride", "player", "haste")], source="cold"),
            rule("buff_tick", [{"op": "damage_target", "damage_milli": 500}], source="cold"),
            rule("buff_expired", [buff("fragile", "enemy", "vulnerable")], source="cold"),
        ]}
        self.assertEqual(recipes.validate(recipe, allow_graph=True, allow_buffs=True), recipe)
        with self.assertRaises(ValueError):
            recipes.validate(recipe, allow_graph=True)
        weaker = deepcopy(recipe)
        self.assertTrue(recipes.fit_effect_strength(weaker, recipes.cost(recipe) - 4,
                                                    "damage_target", "damage_milli", 100))
        self.assertEqual(weaker["rules"][2]["source"], "cold")
        self.assertEqual(weaker["rules"][0]["actions"][0]["every_ms"], 500)

    def test_rejects_cycles_and_enemy_damage_without_an_enemy(self):
        cycle = {"id": "cycle", "version": 2, "rules": [
            rule("buff_applied", [buff("second", "player", "jump")], source="first"),
            rule("buff_expired", [buff("first", "player", "haste")], source="second"),
        ]}
        with self.assertRaisesRegex(ValueError, "cycle"):
            recipes.validate(cycle, allow_graph=True, allow_buffs=True)
        cycle["rules"] = [
            rule("dash", [buff("first", "player", "haste")], cooldown=600),
            rule("buff_expired", [{"op": "damage_target", "damage_milli": 500}], source="first"),
        ]
        with self.assertRaisesRegex(ValueError, "require a hit"):
            recipes.validate(cycle, allow_graph=True, allow_buffs=True)
