# District cut

Original horizontal slash authored for World Override and rendered with [PixelFX](https://github.com/patch-gg/pixelfx), revision `5294518ce7c72e48b6100a744596e0acf57f2826`. The adjacent source is intended for the PixelFX checkout. PixelFX is MIT licensed; see `PIXELFX-LICENSE.txt`.

`district-cut.png` is a transparent 3 × 3 sheet of nine 96 × 48 frames, played left-to-right then top-to-bottom at 25 fps. The effect faces right and its origin is pixel (16, 24) within each frame. Mirror for a left-facing attack and use nearest-neighbor filtering. The final two frames are empty.

## Companion feathers

The angel impact uses PixelFX `holy/feather-burst` at the same revision. Export with
`node tools/render.mjs holy/feather-burst --sheet --fps 16 --no-actor`.
Keep the first ten frames, scale each from 160 × 160 to 80 × 80 using nearest neighbor, and pack them into five columns.
The display origin after scaling is (40, 30). See `PIXELFX-LICENSE.txt`.
