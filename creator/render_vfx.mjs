// Run only the installed PixelFX renderer with validated recipe parameters.
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [checkout, destination, effect, color, seed] = process.argv.slice(2);
const { loadEffect, renderFrames, spriteSheet } =
    await import(pathToFileURL(join(checkout, "tools/lib/fxlib.mjs")).href);
const fx = await loadEffect(effect);
const rgb = [1, 3, 5].map(index => parseInt(color.slice(index, index + 2), 16));
const stops = [[.17, 0], [.36, 0], [.64, 0], [1, 0], [1, .38], [1, .75]];
const palette = stops.map(([scale, light]) => "#" + rgb.map(channel =>
    Math.round(channel * scale * (1 - light) + 255 * light).toString(16).padStart(2, "0")).join(""));
const frames = renderFrames(fx, {fps: 16, seed: Number(seed), bg: "none", actor: false, options: {palette}});
const shrink = Math.max(1, Math.ceil(Math.max(frames.w, frames.h) / 144));
if (shrink > 1) {
    const originalWidth = frames.w;
    frames.w = Math.ceil(frames.w / shrink);
    frames.h = Math.ceil(frames.h / shrink);
    for (const frame of frames.frames) {
        const pixels = new Uint8ClampedArray(frames.w * frames.h * 4);
        for (let y = 0; y < frames.h; y++) {
            for (let x = 0; x < frames.w; x++) {
                const start = (y * shrink * originalWidth + x * shrink) * 4;
                pixels.set(frame.clear.subarray(start, start + 4), (y * frames.w + x) * 4);
            }
        }
        frame.clear = pixels;
    }
    fx.meta.origin = fx.meta.origin.map(coordinate => Math.round(coordinate / shrink));
}
const sheet = spriteSheet(fx, frames, "effect");
writeFileSync(join(destination, "sheet.png"), sheet.png);
process.stdout.write(JSON.stringify(sheet.json.meta.pixelfx));
