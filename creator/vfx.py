"""Content-addressed PixelFX sheets built by a bounded, fixed renderer."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
from pathlib import Path

from . import diagnostics, recipes
from .gateway import GatewayError

REVISION = "5294518ce7c72e48b6100a744596e0acf57f2826"
FORMATS = recipes.GRAPH["operations"]["play_vfx"]["fields"]["effect"]
MAX_PNG = 524288
MAX_LIBRARY = 512
TAGS = {
    "ice/frost-nova": ["ice", "snow", "crystal", "burst", "冰", "冰晶"],
    "fire/fire-ring": ["fire", "flame", "ring", "火焰", "火环"],
    "lightning/ball-lightning": ["lightning", "electric", "orb", "闪电", "电球"],
    "arcane/magic-circle-cast": ["arcane", "circle", "rune", "法阵", "魔法"],
    "impacts/bullet-impact": ["bullet", "impact", "spark", "格挡", "火花"],
    "holy/feather-burst": ["holy", "feather", "angel", "天使", "羽毛"],
    "shadow/black-hole": ["shadow", "void", "vortex", "黑洞", "漩涡"],
    "nature/leaf-storm": ["nature", "leaves", "wind", "叶子", "风暴"],
}


class PixelEffects:
    def __init__(self, directory):
        self.directory = directory / "vfx"
        location = os.environ.get("CREATOR_PIXELFX_DIR")
        self.checkout = Path(location).resolve() if location else directory / "pixelfx"
        self.node = shutil.which("node")
        self.available = bool(self.node and (self.checkout / "tools/lib/fxlib.mjs").is_file())
        self._render_lock = threading.Lock()

    @staticmethod
    def _key(spec):
        data = json.dumps([REVISION, 1, spec], sort_keys=True, separators=(",", ":"))
        return hashlib.sha256(data.encode()).hexdigest()

    def _entry(self, asset_id):
        if not re.fullmatch(r"[0-9a-f]{64}", asset_id):
            return None
        try:
            return json.loads((self.directory / asset_id / "entry.json").read_text())
        except (OSError, ValueError):
            return None

    def find(self, query, limit=4):
        words = set(re.findall(r"[a-z0-9]+|[\u3400-\u9fff]+", query.casefold()))
        matches = []
        for folder in self.directory.glob("*"):
            entry = self._entry(folder.name)
            if not entry:
                continue
            terms = entry["tags"]
            hits = sum(any(word == term or (not word.isascii() and term in word) for term in terms) for word in words)
            if hits:
                matches.append((hits, entry["asset"]["id"], entry))
        return [{"asset_id": entry["asset"]["id"], **entry["spec"], "tags": entry["tags"]}
                for _, _, entry in sorted(matches, reverse=True)[:limit]]

    def png(self, asset_id):
        if self._entry(asset_id) is None:
            return None
        try:
            return (self.directory / asset_id / "sheet.png").read_bytes()
        except FileNotFoundError:
            return None

    def render(self, action):
        spec = {"effect": action["effect"], "color": action["color"].lower(), "seed": action["seed"]}
        if spec["effect"] not in FORMATS:
            raise ValueError("未知的 PixelFX 渲染器。")
        asset_id = self._key(spec)
        if entry := self._entry(asset_id):
            return entry["asset"]
        if not self.available:
            raise GatewayError("PixelFX 渲染服务尚未配置。")
        if not self._render_lock.acquire(timeout=1):
            raise GatewayError("PixelFX 正在渲染另一份特效，请稍后重试。")
        try:
            if entry := self._entry(asset_id):
                return entry["asset"]
            return self._render_new(asset_id, spec)
        finally:
            self._render_lock.release()

    def _render_new(self, asset_id, spec):
        self.directory.mkdir(parents=True, exist_ok=True)
        if sum(1 for _ in self.directory.glob("*/entry.json")) >= MAX_LIBRARY:
            raise ValueError("PixelFX 素材库已满，可以复用已生成的特效。")
        with tempfile.TemporaryDirectory(prefix=".render-", dir=self.directory) as folder:
            job = Path(folder) / "asset"
            job.mkdir()
            command = [self.node, str(Path(__file__).with_name("render_vfx.mjs")), str(self.checkout), str(job),
                       spec["effect"], spec["color"], str(spec["seed"])]
            try:
                result = subprocess.run(command, cwd=folder, env={"PATH": os.defpath},
                                        capture_output=True, timeout=4, check=True)
                meta = json.loads(result.stdout)
                width, height = meta["frameSize"]
                x, y = meta["pivot"]
                columns, frames, fps = (meta[key] for key in ("columns", "frames", "fps"))
                expected = (width * columns, height * ((frames + columns - 1) // columns))
                png = (job / "sheet.png").read_bytes()
                if (not 1 <= width <= 256 or not 1 <= height <= 256 or not 1 <= columns <= frames <= 64
                        or not 0 <= x <= width or not 0 <= y <= height or fps != 16
                        or len(png) > MAX_PNG or max(expected) > 2048
                        or png[:8] != b"\x89PNG\r\n\x1a\n"
                        or tuple(int.from_bytes(png[start:start + 4], "big") for start in (16, 20)) != expected):
                    raise ValueError("invalid frame sheet")
            except (OSError, subprocess.SubprocessError, KeyError, ValueError, TypeError) as error:
                raise GatewayError("PixelFX 特效渲染失败，请尝试其他效果。") from error
            asset = dict(id=asset_id, width=width, height=height, columns=columns, frames=frames, fps=fps, x=x, y=y)
            entry = {"source": "PixelFX", "revision": REVISION, "spec": spec, "asset": asset,
                     "tags": [*TAGS[spec["effect"]], spec["color"]]}
            (job / "entry.json").write_text(json.dumps(entry, ensure_ascii=False))
            try:
                job.rename(self.directory / asset_id)
            except OSError:
                if not self._entry(asset_id):
                    raise
            else:
                diagnostics.event("vfx.generated", asset_id=asset_id, spec=spec, bytes=len(png))
            return asset
