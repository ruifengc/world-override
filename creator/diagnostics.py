"""Local diagnostics for model requests, kept separate from the in-game history."""

import json
import logging
import os
import re
import time
from logging.handlers import RotatingFileHandler

LOGGER = logging.getLogger("world_override.creator")
TOKEN = re.compile(r"(?<![A-Za-z0-9_-])(?:[A-Za-z0-9_-]{43}|sk-[A-Za-z0-9_-]{16,})(?![A-Za-z0-9_-])")


class PrivateRotatingFileHandler(RotatingFileHandler):
    def _open(self):
        return open(self.baseFilename, self.mode, encoding=self.encoding,
                    opener=lambda path, flags: os.open(path, flags, 0o600))


def configure(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    if LOGGER.handlers:
        return
    handler = PrivateRotatingFileHandler(path, maxBytes=4 * 1024 * 1024, backupCount=4, encoding="utf-8")
    handler.setFormatter(logging.Formatter('{"time":"%(asctime)sZ",%(message)s}', datefmt="%Y-%m-%dT%H:%M:%S"))
    handler.formatter.converter = time.gmtime
    LOGGER.addHandler(handler)
    LOGGER.setLevel(logging.INFO)
    LOGGER.propagate = False


def event(name, **fields):
    if not LOGGER.handlers:
        return
    payload = json.dumps({"event": name, **fields}, ensure_ascii=False, separators=(",", ":"))
    for variable in ("CREATOR_GATEWAY_KEY", "OPENAI_API_KEY"):
        if secret := os.environ.get(variable):
            payload = payload.replace(json.dumps(secret, ensure_ascii=False)[1:-1], "[redacted]")
    LOGGER.info("%s", TOKEN.sub("[redacted]", payload)[1:-1])
