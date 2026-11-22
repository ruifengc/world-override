import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from threading import Thread
from types import SimpleNamespace
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from zipfile import ZipFile

from creator.access import AccessError
from creator.runs import RunStore
from creator.server import CreatorServer
from creator.service import CreatorService

RUN_ID = "a" * 32
FIRST_QUOTE = "b" * 32
SECOND_QUOTE = "c" * 32
PREVIEW = {"state": "preview", "cost": 3, "plan": {"name": "LED"}}


class RunAPITests(unittest.TestCase):
    def test_recipe_delivery_is_free_scoped_validated_and_confirmed_once(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            atlas = root / "atlas.zip"
            with ZipFile(atlas, "w"):
                pass
            plan = {"kind": "rewrite", "name": "Stars", "light": None, "stats": [], "buffs": [],
                    "recipe": {"version": 2, "id": "stars", "rules": [
                        {"event": "install", "cooldown_ms": 0, "actions": [
                            {"op": "spawn_field", "id": "ring", "anchor": "player", "style": "energy",
                             "color": "#ffda7b", "radius": 42, "light_radius": 60, "every_ms": 700, "ms": 0,
                             "layers": [{"id": "gold", "search": "star", "tint": "#ffda7b", "count": 4,
                                         "radius_pct": 100, "spin_deg_s": 135, "size": 12, "flash": "hit"}]},
                        ]},
                    ]}}
            gateway = SimpleNamespace(propose=lambda context: plan)
            service = CreatorService(root, atlas, gateway, agent_enabled=False)
            key = service.access.issue("recipe owner", 0)
            key_id = service.access.authenticate(key)["id"]
            other_key_id = service.access.authenticate(service.access.issue("other", 0))["id"]
            context = {"opened": False, "owned": {}, "recipes": True, "recipe_deliveries": True,
                       "recipe_effect_graph": True, "recipe_area_fields": True, "recipe_visual_layers": True}
            poll = {"op": "deliveries", "version": 1, "run_id": RUN_ID, "context": context}
            with self.assertRaises(AccessError):
                service.deliver_recipe(key_id, RUN_ID, "new ring")
            self.assertEqual(service.preview(key_id, poll)["deliveries"], [])
            wrong_run = "d" * 32
            service.preview(key_id, {**poll, "run_id": wrong_run})
            service.preview(other_key_id, poll)
            with self.assertRaisesRegex(ValueError, "one gameplay recipe"):
                service.deliver_recipe(key_id, RUN_ID, "missing recipe",
                                       {"kind": "rewrite", "name": "Speed", "light": None, "buffs": [],
                                        "stats": [{"stat": "move_speed", "steps": 1}]})
            with patch.object(service, "_recipe_asset", return_value=73) as sprite:
                delivery = service.deliver_recipe(key_id, RUN_ID, "new ring")
                sprite.assert_called_once_with("star")
            request_id = delivery["id"]
            self.assertEqual(service.preview(other_key_id, poll)["deliveries"], [])
            self.assertEqual(service.preview(key_id, {**poll, "run_id": wrong_run})["deliveries"], [])
            legacy = {key: value for key, value in poll.items() if key != "context"}
            self.assertEqual(service.preview(key_id, legacy)["deliveries"], [])
            [item] = service.preview(key_id, poll)["deliveries"]
            self.assertEqual(item["id"], request_id)
            self.assertEqual(item["rewrite"], {"state": "preview", "source": "delivery", "cost": 0,
                                               "plan": plan, "recipe_sprites": {"gold": 73}})
            confirm = {"op": "confirm", "version": 1, "run_id": RUN_ID, "request_id": request_id}
            with self.assertRaises(AccessError):
                service.preview(other_key_id, confirm)
            accepted = service.preview(key_id, confirm)
            self.assertEqual(accepted["run_revision"], 1)
            self.assertEqual(service.preview(key_id, confirm), accepted)
            self.assertEqual(service.preview(key_id, poll)["deliveries"], [])
            self.assertEqual(service.access.authenticate(key)["remaining"], 0)

    def test_confirmations_are_scoped_paginated_and_idempotent(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            atlas = root / "atlas.zip"
            with ZipFile(atlas, "w"):
                pass
            service = CreatorService(root, atlas, SimpleNamespace(), agent_enabled=False)
            key = service.access.issue("owner", 5)
            other_key = service.access.issue("other", 5)
            key_id = service.access.authenticate(key)["id"]
            for request_id in (FIRST_QUOTE, SECOND_QUOTE):
                service.runs.record(key_id, RUN_ID, request_id, "light", PREVIEW)
            service.runs.CONFIRMATION_PAGE_SIZE = 1

            with CreatorServer(("127.0.0.1", 0), service, None) as server:
                thread = Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    def call(path, token=key, body=None):
                        data = None if body is None else json.dumps(body).encode()
                        request = Request(f"http://127.0.0.1:{server.server_port}{path}", data=data,
                                          headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
                        with urlopen(request, timeout=3) as response:
                            return json.load(response)

                    path = f"/v1/runs/{RUN_ID}/rewrites"
                    self.assertEqual(call(path)["confirmed_rewrites"], [])
                    with self.assertRaises(HTTPError) as unauthorized:
                        call(path, token=other_key)
                    self.assertEqual(unauthorized.exception.code, 404)

                    for request_id, revision in ((SECOND_QUOTE, 1), (FIRST_QUOTE, 2), (SECOND_QUOTE, 1)):
                        result = call("/v1/preview", body={"op": "confirm", "version": 1,
                                                          "run_id": RUN_ID, "request_id": request_id})
                        self.assertEqual(result["run_revision"], revision)

                    first_page = call(path)
                    self.assertTrue(first_page["has_more"])
                    self.assertEqual(first_page["confirmed_rewrites"][0]["request_id"], SECOND_QUOTE)
                    self.assertEqual(first_page["confirmed_rewrites"][0]["quote"]["state"], "accepted")
                    last_page = call(f"{path}?after={first_page['next_after']}")
                    self.assertFalse(last_page["has_more"])
                    self.assertEqual(last_page["confirmed_rewrites"][0]["request_id"], FIRST_QUOTE)
                finally:
                    server.shutdown()
                    thread.join(timeout=3)

    def test_migrates_existing_confirmations_in_historical_quote_order(self):
        with tempfile.TemporaryDirectory() as directory:
            database = Path(directory) / "old.sqlite3"
            with sqlite3.connect(database) as db:
                db.execute("""CREATE TABLE creator_run_entries (
                    sequence INTEGER PRIMARY KEY, key_id INTEGER, run_id TEXT, request_id TEXT,
                    prompt TEXT, result TEXT, state TEXT, UNIQUE (key_id, run_id, request_id))""")
                db.executemany("""INSERT INTO creator_run_entries
                    (key_id, run_id, request_id, prompt, result, state) VALUES (1, ?, ?, 'light', ?, ?)""",
                               [(RUN_ID, FIRST_QUOTE, json.dumps(PREVIEW), "accepted"),
                                (RUN_ID, SECOND_QUOTE, json.dumps(PREVIEW), "preview")])

            for _ in range(2):
                store = RunStore(database)
                result = store.confirmed_rewrites(1, RUN_ID)
                self.assertEqual(result["next_after"], 1)
                self.assertEqual(len(result["confirmed_rewrites"]), 1)
            self.assertEqual(store.confirm(1, RUN_ID, SECOND_QUOTE)["run_revision"], 2)
