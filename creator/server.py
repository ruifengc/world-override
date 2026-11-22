"""HTTP service for the creator. Bind to loopback for local development."""

import argparse
import json
import os
import re
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .access import AccessError, AccessStore
from .agent_quote import QuoteTimeout
from .gateway import Gateway, GatewayError
from .lighting import RULES
from .runs import RunStore
from .service import CreatorService, deliver_challenge
from . import diagnostics

ROOT = Path(__file__).resolve().parents[1]
DATA = Path(os.environ.get("CREATOR_DATA_DIR", str(ROOT / ".creator-data")))
MAX_BODY = 65536

class CreatorServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, service, allowed_origin):
        super().__init__(address, CreatorHandler)
        self.service = service
        self.allowed_origin = allowed_origin

    def get_request(self):
        connection, address = super().get_request()
        connection.settimeout(12)
        return connection, address


class CreatorHandler(BaseHTTPRequestHandler):
    server_version = "WorldOverrideCreator/1"

    def log_message(self, *_args):
        pass

    def send_payload(self, status, payload, media_type):
        self.send_response(status)
        self.send_header("Content-Type", media_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        origin = self.headers.get("Origin")
        if origin and origin == self.server.allowed_origin:
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.end_headers()
        if payload:
            self.wfile.write(payload)

    def send_json(self, status, data):
        self.send_payload(status, json.dumps(data, ensure_ascii=False).encode(), "application/json; charset=utf-8")

    def authorize(self):
        header = self.headers.get("Authorization", "")
        if not re.fullmatch(r"Bearer [A-Za-z0-9_-]{43}", header):
            raise AccessError(401, "invalid_key", "Invalid, expired, or revoked key")
        return self.server.service.access.authenticate(header.removeprefix("Bearer "))

    def read_request(self):
        if self.headers.get_content_type() != "application/json":
            raise ValueError("request must use JSON")
        length = int(self.headers.get("Content-Length", "0"))
        if not 0 < length <= MAX_BODY:
            raise ValueError("invalid request size")
        payload = self.rfile.read(length)
        if len(payload) != length:
            raise ValueError("incomplete request")
        return json.loads(payload)

    def do_OPTIONS(self):
        if self.server.allowed_origin and self.headers.get("Origin") == self.server.allowed_origin:
            self.send_payload(204, b"", "text/plain")
        else:
            self.send_json(403, {"error": "origin_not_allowed"})

    def do_GET(self):
        self.handle_request("GET")

    def do_POST(self):
        self.handle_request("POST")

    def handle_request(self, method):
        try:
            if method == "GET" and self.path == "/health":
                self.send_json(200, {"status": "ok", "protocol": RULES["version"]})
                return
            key = self.authorize()
            if method == "POST" and self.path == "/v1/preview":
                result = self.server.service.preview(key["id"], self.read_request())
                self.send_json(200, result)
            elif method == "GET" and self.path == "/v1/quota":
                self.send_json(200, {"remaining": key["remaining"]})
            elif method == "GET" and (match := re.fullmatch(r"/v1/runs/([0-9a-f]{32})/rewrites(?:\?after=([0-9]{1,18}))?", self.path)):
                run_id, cursor = match.groups()
                self.send_json(200, self.server.service.runs.confirmed_rewrites(key["id"], run_id, int(cursor or 0)))
            elif method == "GET" and (match := re.fullmatch(r"/v1/vfx/([0-9a-f]{64})\.png", self.path)):
                png = self.server.service.vfx.png(match[1])
                if png is None:
                    self.send_json(404, {"error": "vfx_not_found"})
                else:
                    self.send_payload(200, png, "image/png")
            elif method == "GET" and (match := re.fullmatch(r"/v1/sprites/([0-9]{1,7})\.png", self.path)):
                try:
                    png = self.server.service.atlas.png(int(match[1]))
                except ValueError:
                    self.send_json(404, {"error": "sprite_not_found"})
                else:
                    self.send_payload(200, png, "image/png")
            else:
                self.send_json(404, {"error": "route_not_found"})
        except AccessError as error:
            diagnostics.event("http.rejected", method=method, status=error.status, reason=error.code)
            message = {"error": error.code}
            if error.code == "quota_exhausted":
                message["remaining"] = 0
            self.send_json(error.status, message)
        except (ValueError, TimeoutError) as error:
            diagnostics.event("http.invalid", method=method, error=type(error).__name__, reason=str(error))
            self.send_json(400, {"error": "invalid_request"})
        except (BrokenPipeError, ConnectionResetError):
            return
        except QuoteTimeout:
            self.send_json(504, {"error": "quote_timeout"})
        except GatewayError as error:
            print(str(error), flush=True)
            self.send_json(502, {"error": "gateway_unavailable"})
        except (OSError, RuntimeError) as error:
            print(f"Creator service failure: {type(error).__name__}", flush=True)
            self.send_json(503, {"error": "creator_unavailable"})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    serve = commands.add_parser("serve")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8765)
    serve.add_argument("--warm-atlas", action="store_true")
    issue = commands.add_parser("issue")
    issue.add_argument("label")
    issue.add_argument("quota", type=int)
    issue.add_argument("--days", type=int, default=7)
    commands.add_parser("keys")
    revoke = commands.add_parser("revoke")
    revoke.add_argument("id", type=int)
    topup = commands.add_parser("topup")
    topup.add_argument("id", type=int)
    topup.add_argument("amount", type=int)
    targets = commands.add_parser("delivery-targets")
    targets.add_argument("key_id", type=int)
    deliver = commands.add_parser("deliver")
    deliver.add_argument("key_id", type=int)
    deliver.add_argument("run_id")
    deliver.add_argument("prompt")
    deliver_recipe = commands.add_parser("deliver-recipe")
    deliver_recipe.add_argument("key_id", type=int)
    deliver_recipe.add_argument("run_id")
    deliver_recipe.add_argument("prompt")
    deliver_recipe.add_argument("--file", type=Path, help="optional authored proposal JSON")
    args = parser.parse_args()

    if args.command in ("serve", "deliver", "deliver-recipe"):
        diagnostics.configure(DATA / ("creator.log" if args.command == "serve" else "creator-delivery.log"))
    if args.command == "serve":
        atlas_path = Path(os.environ.get("CREATOR_ATLAS_ZIP", str(ROOT / "pixel-art-16x16-1.4m.zip")))
        service = CreatorService(DATA, atlas_path, Gateway(), agent_enabled=os.environ.get("CREATOR_AGENT", "0") == "1")
        if args.warm_atlas:
            service.atlas.search("lantern", limit=1)
        with CreatorServer((args.host, args.port), service, os.environ.get("CREATOR_ALLOWED_ORIGIN")) as server:
            print(f"Creator listening on {args.host}:{args.port}", flush=True)
            server.serve_forever()
        return

    if args.command == "deliver-recipe":
        atlas_path = Path(os.environ.get("CREATOR_ATLAS_ZIP", str(ROOT / "pixel-art-16x16-1.4m.zip")))
        agent_enabled = not args.file and os.environ.get("CREATOR_AGENT", "0") == "1"
        service = CreatorService(DATA, atlas_path, Gateway(), agent_enabled=agent_enabled)
        try:
            candidate = json.loads(args.file.read_text()) if args.file else None
            if args.file and not isinstance(candidate, dict):
                raise ValueError("Recipe proposal file must contain a JSON object")
            result = service.deliver_recipe(args.key_id, args.run_id, args.prompt, candidate)
        except (AccessError, GatewayError, OSError, ValueError) as error:
            diagnostics.event("delivery.recipe_failed", key_id=args.key_id, run_id=args.run_id, error=str(error),
                              cause=str(error.__cause__)[:240] if error.__cause__ else None)
            parser.exit(1, f"{error}\n")
        print(json.dumps(result, ensure_ascii=False))
        return

    if args.command in ("delivery-targets", "deliver"):
        database = DATA / "access.sqlite3"
        AccessStore(database)
        runs = RunStore(database)
        try:
            result = (runs.delivery_targets(args.key_id) if args.command == "delivery-targets"
                      else deliver_challenge(runs, Gateway(), args.key_id, args.run_id, args.prompt))
        except (AccessError, GatewayError, ValueError) as error:
            parser.exit(1, f"{error}\n")
        print(json.dumps(result, ensure_ascii=False))
        return

    store = AccessStore(DATA / "access.sqlite3")
    if args.command == "issue":
        if args.days < 1:
            parser.error("--days must be positive")
        print(store.issue(args.label, args.quota, int(time.time()) + args.days * 86400))
    elif args.command == "keys":
        print(json.dumps(store.list_keys(), ensure_ascii=False, indent=2))
    elif args.command == "revoke":
        store.revoke(args.id)
    else:
        store.topup(args.id, args.amount)


if __name__ == "__main__":
    main()
