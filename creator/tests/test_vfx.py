import json
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from creator import recipes
from creator.vfx import PixelEffects


class PixelEffectsTests(unittest.TestCase):
    def test_generated_effect_requires_capability_and_known_renderer(self):
        action = {"op": "play_vfx", "id": "frost", "effect": "ice/frost-nova",
                  "color": "#64abff", "seed": 42, "size": 96, "anchor": "player"}
        recipe = {"version": 2, "id": "frost_parry", "rules": [
            {"event": "parry", "cooldown_ms": 250, "actions": [action]},
        ]}
        with self.assertRaisesRegex(ValueError, "PixelFX"):
            recipes.validate(recipe, allow_graph=True)
        self.assertEqual(recipes.validate(recipe, allow_graph=True, allow_vfx=True), recipe)
        self.assertEqual(recipes.cost(recipe), 3)
        action["effect"] = "ice/*"
        with self.assertRaisesRegex(ValueError, "invalid effect"):
            recipes.validate(recipe, allow_graph=True, allow_vfx=True)

    def test_saved_variant_is_searchable_and_reused_across_service_restarts(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            library = PixelEffects(root)
            spec = {"effect": "ice/frost-nova", "color": "#64abff", "seed": 42}
            asset_id = library._key(spec)
            folder = root / "vfx" / asset_id
            folder.mkdir(parents=True)
            asset = {"id": asset_id, "width": 64, "height": 64, "columns": 1,
                     "frames": 1, "fps": 16, "x": 32, "y": 32}
            (folder / "entry.json").write_text(json.dumps({
                "source": "PixelFX", "asset": asset, "spec": spec,
                "tags": ["ice", "冰晶", "#64abff"],
            }))
            (folder / "sheet.png").write_bytes(b"example sheet")
            restarted = PixelEffects(root)
            with patch.object(restarted, "_render_new", side_effect=AssertionError("cache miss")):
                self.assertEqual(restarted.render({**spec, "color": "#64ABFF", "size": 72}), asset)
            self.assertEqual(restarted.find("蓝色冰晶")[0]["asset_id"], asset_id)
            self.assertEqual(restarted.png(asset_id), b"example sheet")
            self.assertIsNone(restarted.png("../sheet"))
