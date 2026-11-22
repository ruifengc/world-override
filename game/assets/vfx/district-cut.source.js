import { fit, clamp, ease } from '../../core/index.js';

export const meta = {
  name: 'District cut', desc: 'A quick forward edge flashes ivory, then resolves into a cool broken trail.',
  tags: ['melee', 'slash', 'directional'], size: [96, 48], origin: [16, 24],
  duration: 0.32, fps: 25, loop: false, bg: 'dark',
  options: { palette: ['#183e4a', '#327585', '#79bbc3', '#d1eeea', '#fff8e7'], seed: 1 }
};
export function draw(p, t, o) {
  const c = fit(o.palette, 5);
  if (t >= 0.28) return;
  const grow = ease.outExpo(clamp((t + 0.025) / 0.085));
  const fade = clamp((t - 0.10) / 0.17);
  const start = 1 + fade * 25, end = 12 + 59 * grow;
  if (end <= start) return;
  const thin = 1 - fade * 0.75;
  // The low trail, hot edge and hairline terminate at different points.
  p.poly([[start, 1], [start + 8, -3 * thin], [end - 10, -5 * thin], [end, -2], [end - 12, 3 * thin], [start + 9, 4 * thin]], c[1], 1);
  p.poly([[start + 3, 0], [start + 12, -2 * thin], [end - 8, -3 * thin], [end, -2], [end - 13, 1 * thin], [start + 10, 2 * thin]], c[fade < 0.45 ? 3 : 2], 1);
  p.line(start + 9, -1, end - 3, -2, c[fade < 0.45 ? 4 : 2], 1);
  p.line(start + 6, 4, end - 20, 3, c[2], 1);
  p.glowLine(start + 12, -1, end - 8, -2, 5, c[2], 0.18 * (1 - fade));
  if (t > 0.045 && t < 0.22) {
    const k = (t - 0.045) / 0.175;
    p.line(end - 4 + k * 4, -4 - k * 5, end + 2 + k * 7, -5 - k * 5, c[4], 1 - k);
    p.line(end - 12 + k * 5, 4 + k * 5, end - 6 + k * 8, 5 + k * 5, c[2], 1 - k);
    p.dot(end - 26 + k * 4, -6 - k * 2, c[2], 0.8 * (1 - k));
  }
}
