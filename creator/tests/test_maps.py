import unittest

from creator import maps, rewrites


class ExpansionTests(unittest.TestCase):
    def test_drafts_vary_but_stay_valid_and_stable_per_quote(self):
        fingerprints = set()
        patterns = set()
        for seed in range(64):
            draft = maps.expansion_draft(f"{seed:032x}", "neon_city")
            self.assertEqual(draft, maps.expansion_draft(f"{seed:032x}", "neon_city"))
            self.assertNotEqual(draft["theme"], "neon_city")
            patterns.add(draft["pattern"])
            route = draft["routes"][0]
            fingerprints.add(tuple((step["gap"], step["rise"], step["width"]) for step in route))
            for route in draft["routes"]:
                self.assertEqual(maps.validate_route({"name": "Rooftops", "route": route})["route"], route)
        self.assertEqual(len(patterns), 4)
        self.assertEqual(len(fingerprints), 64)

    def test_materializes_generated_rooms_and_preserves_explicit_terrain(self):
        concrete = {"name": "Road", "route": [{"gap": 0, "rise": 0, "width": 84}] * 2}
        generated = {"name": "Continuation", "route": "generated"}
        map_spec = {"name": "Section", "environment": {"version": 1, "theme": "garden", "weather": "clear",
                                                       "accent": "#485d52"}, "stages": [concrete, generated]}
        candidate = {"kind": "rewrite", "name": "Section", "light": None, "stats": [], "buffs": [],
                     "challenge": map_spec}
        context = rewrites.validate_context({"opened": True, "owned": {}, "challenge_content": True,
                                             "interactive_trials": True, "combat_trials": True, "linked_trials": True,
                                             "map_patches": True, "world_maps": True})
        draft = maps.expansion_draft("1" * 32)
        materialized = rewrites.validate_for_client(maps.materialize(candidate, draft), context)["challenge"]
        self.assertEqual(materialized["environment"], map_spec["environment"])
        self.assertEqual(materialized["stages"][0], concrete)
        self.assertEqual(materialized["stages"][1], {**generated, "route": draft["routes"][1]})
        self.assertEqual(candidate["challenge"]["stages"][1], generated)
