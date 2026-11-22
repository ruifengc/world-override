import unittest
from copy import deepcopy
from types import SimpleNamespace
from unittest.mock import patch

from creator import agent_quote, recipes, rewrites


def impact_recipe():
    return {
        "version": 1,
        "id": "ice_parry",
        "rules": [
            {"event": "parry", "cooldown_ms": 1200, "actions": [
                {"op": "projectile", "id": "ice", "search": "ice ball", "color": "#87ddff", "speed": 220, "ms": 950},
            ]},
            {"event": "projectile_hit", "source": "ice", "cooldown_ms": 0, "actions": [
                {"op": "status", "effect": "slow", "strength": 1, "ms": 1000},
                {"op": "status", "effect": "haste", "strength": 1, "ms": 1000},
            ]},
        ],
    }


class RecipeTests(unittest.TestCase):
    def test_guard_default_is_a_player_recipe(self):
        profile = deepcopy(recipes.DEFAULT)
        self.assertEqual(recipes.validate(profile), profile)
        profile["rules"][0]["actions"][0]["end_ms"] = 195
        self.assertEqual(recipes.validate(profile), profile)
        profile["rules"][0]["actions"].pop()
        with self.assertRaises(ValueError):
            recipes.validate(profile)

    def test_hit_rules_are_bound_to_local_projectile_and_cannot_recurse(self):
        recipe = impact_recipe()
        self.assertEqual(recipes.validate(recipe), recipe)
        recipe["rules"][1]["source"] = "another_ice_ball"
        with self.assertRaisesRegex(ValueError, "must name a projectile"):
            recipes.validate(recipe)
        recipe["rules"][1]["source"] = "ice"
        projectile = deepcopy(recipe["rules"][0]["actions"][0])
        projectile["id"] = "another_ice_ball"
        recipe["rules"][1]["actions"].append(projectile)
        with self.assertRaisesRegex(ValueError, "cannot spawn"):
            recipes.validate(recipe)

    def test_recipe_requires_negotiated_capability_and_counts_toward_price(self):
        request = {"kind": "rewrite", "name": "Ice", "light": None, "stats": [], "buffs": [], "recipe": impact_recipe()}
        legacy = rewrites.validate_context({"opened": True, "owned": {}})
        with self.assertRaisesRegex(ValueError, "invalid rewrite fields"):
            rewrites.validate_for_client(request, legacy)
        active = rewrites.validate_context({"opened": True, "owned": {}, "recipes": True})
        result = rewrites.validate_for_client(request, active)
        self.assertEqual(rewrites.cost(result), 21)
        self.assertIsNone(rewrites.fit_budget(result, 20, active)[0])
        self.assertEqual(rewrites.fit_budget(result, 21, active)[0], result)


    def test_unlimited_jumps_are_a_single_purchase_with_no_finite_substitution(self):
        plan = {"kind": "rewrite", "name": "Unlimited", "light": None, "buffs": [],
                "stats": [{"stat": "unlimited_air_jump", "steps": 1}]}
        context = rewrites.validate_context({"opened": True, "owned": {}, "unlimited_air_jump": True})
        self.assertEqual(rewrites.validate_for_client(plan, context), plan)
        self.assertEqual(rewrites.cost(plan), 48)
        rejected, changes = rewrites.fit_budget(plan, 47, context)
        self.assertIsNone(rejected)
        self.assertIn("当前可用 47 点", changes[-1])
        self.assertEqual(rewrites.fit_budget(plan, 48, context)[0], plan)
        owned = {**context, "owned": {"air_jump": 2}}
        self.assertEqual(rewrites.fit_budget(plan, 48, owned)[0], plan)
        upgraded = {**context, "owned": {"unlimited_air_jump": 1}}
        self.assertIsNone(rewrites.fit_budget(plan, 48, upgraded)[0])
        legacy = rewrites.validate_context({"opened": True, "owned": {}})
        with self.assertRaisesRegex(ValueError, "unknown or repeated stat"):
            rewrites.validate_for_client(plan, legacy)


    def test_four_jumps_and_stars_preserve_the_bundle_when_fitting_budget(self):
        plan = {"kind": "rewrite", "name": "Four jumps with stars", "light": None, "buffs": [],
                "stats": [{"stat": "air_jump", "steps": 3}],
                "spawns": [{"trigger": "jump", "search": "glowing star", "radius": 32,
                            "duration": 1, "color": "#ffe8a6"}]}
        context = rewrites.validate_context({"opened": False, "owned": {}, "spawn_events": True,
                                             "expanded_air_jumps": True, "unlimited_air_jump": True})
        valid = rewrites.validate_for_client(plan, context)
        exact, changes = rewrites.fit_budget(valid, 41, context)
        self.assertEqual(exact, valid)
        self.assertFalse(changes)
        cheaper, changes = rewrites.fit_budget(valid, 38, context)
        self.assertEqual(cheaper["stats"][0]["steps"], 2)
        self.assertEqual(cheaper["spawns"], valid["spawns"])
        self.assertIn("需 41 点", changes[-1])
        unlimited = deepcopy(valid)
        unlimited["stats"] = [{"stat": "unlimited_air_jump", "steps": 1}]
        self.assertEqual(rewrites.fit_budget(unlimited, 38, context),
                         (None, ["无限空中跳跃组合至少需要 53 点异常值，当前可用 38 点"]))
        legacy = rewrites.validate_context({"opened": False, "owned": {}, "spawn_events": True})
        self.assertEqual(rewrites.fit_budget(valid, 41, legacy)[0]["stats"][0]["steps"], 2)


    def test_two_second_shield_is_priced_and_keeps_cadence_when_discounted(self):
        shield = {"version": 2, "id": "shield", "rules": [
            {"event": "interval", "cooldown_ms": 2000,
             "actions": [{"op": "absorb_damage", "points": 1, "ms": 2000}]},
        ]}
        recipes.validate(shield, allow_graph=True)
        self.assertEqual(recipes.cost(shield), 22)
        self.assertTrue(recipes.fit_shield_duration(shield, 14))
        self.assertEqual(shield["rules"][0]["cooldown_ms"], 2000)
        self.assertEqual(shield["rules"][0]["actions"][0]["ms"], 400)
        self.assertEqual(recipes.cost(shield), 14)
        with self.assertRaises(ValueError):
            recipes.validate(shield)

    def test_pickup_effect_cost_inherits_spawn_frequency_and_rejects_cycles(self):
        apple = {"op": "spawn_pickup", "id": "apple", "search": "apple", "color": "#ea6767", "ms": 0}
        recipe = {"version": 2, "id": "healing", "rules": [
            {"event": "install", "cooldown_ms": 0, "actions": [apple]},
            {"event": "pickup", "cooldown_ms": 0, "source": "apple",
             "actions": [{"op": "modify_health", "amount": 1}]},
        ]}
        self.assertEqual(recipes.cost(recipes.validate(recipe, allow_graph=True)), 10)
        recipe["rules"][0].update(event="interval", cooldown_ms=2000)
        apple["ms"] = 5000
        self.assertEqual(recipes.cost(recipes.validate(recipe, allow_graph=True)), 15)
        recipe["rules"][0].update(event="pickup", source="extra", cooldown_ms=0)
        recipe["rules"][1]["actions"].append({**apple, "id": "extra"})
        with self.assertRaisesRegex(ValueError, "cycle"):
            recipes.validate(recipe, allow_graph=True)


    def test_area_damage_requires_the_field_capability_and_keeps_its_shape_when_discounted(self):
        field = {"op": "spawn_field", "id": "ember", "anchor": "player", "style": "flame",
                 "color": "#ff7824", "radius": 42, "light_radius": 60, "every_ms": 1000, "ms": 0}
        ring = {"version": 2, "id": "ember_ring", "rules": [
            {"event": "install", "cooldown_ms": 0, "actions": [field]},
            {"event": "field_tick", "source": "ember", "cooldown_ms": 0,
             "actions": [{"op": "area_damage", "damage_milli": 500}]},
        ]}
        recipes.validate(ring, allow_graph=True, allow_area=True)
        with self.assertRaisesRegex(ValueError, "does not support area effects"):
            recipes.validate(ring, allow_graph=True)
        self.assertTrue(recipes.can_open(ring))
        self.assertEqual(recipes.cost(ring), 28)
        plan = {"kind": "rewrite", "name": "Ember ring", "stats": [], "buffs": [], "light": None, "recipe": ring}
        context = rewrites.validate_context({"opened": False, "owned": {}, "recipes": True,
                                             "recipe_effect_graph": True, "recipe_area_fields": True})
        quote, changes = rewrites.fit_budget(plan, 22, context)
        self.assertEqual(rewrites.cost(quote), 22)
        self.assertEqual(quote["recipe"]["rules"][0]["actions"][0], field)
        self.assertIn("降低每次范围伤害", changes[-1])
        ring["rules"][1]["source"] = "other"
        with self.assertRaisesRegex(ValueError, "must name a field"):
            recipes.validate(ring, allow_graph=True, allow_area=True)


try:
    import aether
except ImportError:
    aether = None


@unittest.skipIf(aether is None, "Aether is optional for the legacy quote service")
class AgentRecipeTests(unittest.TestCase):
    def test_invalid_candidate_receives_feedback_before_returning_a_preview(self):
        recipe = impact_recipe()
        correct = {"kind": "rewrite", "name": "Ice", "light": None, "stats": [], "buffs": [], "recipe": recipe}
        bad = deepcopy(correct)
        bad["recipe"]["rules"][1]["source"] = "wrong_id"

        class Model:
            def __init__(self, *_args, **_kwargs):
                self.calls = 0

            async def decide(self, snapshot, _tools):
                import json
                self.calls += 1
                if self.calls == 2:
                    messages = snapshot["context"]["messages"]
                    if "must name a projectile" not in str(messages):
                        raise AssertionError("model did not receive validator feedback")
                return aether.Decision(content=json.dumps(bad if self.calls == 1 else correct))

            async def aclose(self):
                pass

        gateway = SimpleNamespace(url="http://127.0.0.1/chat/completions", key="fixture", model="fixture",
                                  instructions=lambda _: "")
        context = {"request": "Ice parry", "balance": 38, "rewrite_context":
                   rewrites.validate_context({"opened": True, "owned": {}, "recipes": True})}
        with patch.object(agent_quote, "check_dependencies", return_value=(aether, Model, None)):
            result = agent_quote.propose(gateway, context, lambda value: {"state": "preview", "plan": value},
                                         None, {})
        self.assertEqual(result["plan"], correct)

    def test_deadline_preserves_checked_budget_result(self):
        import asyncio

        candidate = {"kind": "rewrite", "name": "Ice", "light": None, "stats": [], "buffs": [], "recipe": impact_recipe()}
        checked = {"state": "declined", "reason": "Needs 21 points", "required_points": 21, "available_points": 12}

        class Model:
            def __init__(self, *_args, **_kwargs):
                self.called = False

            async def decide(self, _snapshot, _tools):
                if self.called:
                    await asyncio.sleep(1)
                self.called = True
                return aether.Decision(calls=(aether.Call("check_candidate", {"candidate": candidate}),),
                                       finish_reason="tool_calls")

            async def aclose(self):
                pass

        gateway = SimpleNamespace(url="http://127.0.0.1/chat/completions", key="fixture", model="fixture",
                                  instructions=lambda _: "")
        context = {"request": "Ice parry", "balance": 12, "rewrite_context":
                   rewrites.validate_context({"opened": True, "owned": {}, "recipes": True})}
        with (
            patch.object(agent_quote, "check_dependencies", return_value=(aether, Model, None)),
            patch.object(agent_quote, "PLANNING_TIMEOUT", 0.25),
        ):
            result = agent_quote.propose(gateway, context, lambda _: checked, None, {})
        self.assertEqual(result, checked)
