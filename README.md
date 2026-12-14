<div align="center">

# glottie

**A tiny, GLib-only Lottie + Telegram `.tgs` renderer written in Vala.**

[![Format](https://img.shields.io/badge/format-Lottie%20%2F%20TGS-00c4cc?style=flat-square)](https://lottie.github.io/)
[![Language](https://img.shields.io/badge/Vala-GLib-6e4a7e?style=flat-square)](https://vala.dev/)
[![Build](https://img.shields.io/badge/build-meson-1f6feb?style=flat-square)](https://mesonbuild.com/)
[![License](https://img.shields.io/badge/license-MIT-3da639?style=flat-square)](LICENSE)

Renders vector animations from the [Lottie](https://lottie.github.io/) family of formats —
plain Bodymovin JSON and gzip-packed Telegram animated stickers — straight to RGBA or PNG.
No Skia, no Cairo, no browser engine. Just GLib and a software rasterizer.

</div>

---

## Why

Lottie is the de-facto **vector animation file format** for the web and mobile. A Lottie file is
JSON that describes a composition: layers, bezier shapes, transforms, keyframes, masks, mattes,
fills, strokes and gradients. Telegram's animated stickers (`.tgs`) are simply that JSON,
gzip-compressed, with a small `meta.stickerPack` block on top.

`glottie` implements that format from scratch:

- a hand-written **JSON parser** and **DEFLATE/gzip inflater**
- a **bezier flattener**, stroker and trim-path engine
- a **supersampled scanline rasterizer** with alpha compositing
- a **PNG encoder**, all in portable Vala
- the same **defensive budgets** applied before the animation model is built

The result is a small static-friendly core that can be dropped into a bot, a thumbnailer,
a test harness or any GLib application.

## Features

| Area | What works |
| --- | --- |
| **Input** | Lottie / Bodymovin JSON, Telegram `.tgs` (gzip), raw bytes, files |
| **Layers** | Shape, precomp, solid, null; parenting; in/out points |
| **Shapes** | Rect, ellipse, bezier path, star / polygon, groups |
| **Paint** | Fill, stroke, linear & radial gradients, opacity, fill rules |
| **Strokes** | Width, caps, joins, miter limit (dash arrays are parsed, not drawn) |
| **Path FX** | Trim paths (start / end / offset) |
| **Masks** | Add and subtract mask modes |
| **Mattes** | Alpha, inverted alpha, luma, inverted luma track mattes |
| **Animation** | Static and keyframed properties, hold frames, cubic-bezier easing |
| **Output** | Premultiplied ARGB frame buffer, straight RGBA bytes, PNG |
| **Metadata** | `meta.stickerPack` — pack, part, number, bot and `/pack` command |

Deliberately **not** supported (and rejected early): repeaters, merge paths, image layers and
assets, text layers, Lottie expressions, and non-normal layer blend modes.

Parsed but not drawn yet: dashed strokes, layer `st`/`sr` time offsets (rendering uses comp
time), and gradient stop alpha unless the stop list has 5 components per stop. Luma mattes use
Rec.709 weights on premultiplied sRGB, without linearization.

## The format

A minimal Lottie document looks like this:

```json
{
  "v": "5.7.4",
  "fr": 60,
  "ip": 0,
  "op": 60,
  "w": 512,
  "h": 512,
  "layers": [ ... ]
}
```

`glottie` reads the root composition, its `assets` comps, and the layer/shape tree underneath.
Properties are either static values or keyframe arrays (`"a": 1`), evaluated at a frame number.
Paths use the usual Lottie vertex encoding (`v`, `i`, `o`, `c`).

A `.tgs` is the same bytes with a gzip header (`1f 8b`):

```text
sticker.tgs  ==  gzip( sticker.json )
```

Reference material:

- [Lottie documentation](https://lottie.github.io/) and [Airbnb Lottie](https://airbnb.io/lottie/)
- [Telegram animated stickers](https://core.telegram.org/stickers#animated-stickers)

## Build

Requirements: **Vala**, **GLib/GObject**, **Meson** and a C compiler.

```sh
meson setup build
meson compile -C build
meson test -C build --print-errorlogs
```

The build produces:

- `build/src/glottie.so` / `glottie.dylib` — the renderer library (`.a` with `--default-library=static`)
- `build/src/glottie.h` and `glottie.vapi` — generated C header and Vala API
- `build/src/glottie` — the command-line front end

## Command line

```text
glottie info   <file.tgs>
glottie render <file.tgs> [-o out.png] [-s 512] [-f 0] [--raw out.rgba]
glottie frames <file.tgs> [-o DIR] [-s 256] [-n 0] [--fps 30]
glottie probe  <file.tgs> [-s 512] [-f 0] -x X -y Y
```

Examples:

```sh
# Inspect canvas, timing, layer counts, content hash and sticker-pack metadata
./build/src/glottie info tests/fixtures/hello.tgs

# Render frame 0 at 512x512
./build/src/glottie render tests/fixtures/gradient.tgs -o gradient.png

# Render a 30 fps sequence into ./frames
./build/src/glottie frames tests/fixtures/animated.tgs -o frames --fps 30

# Read one pixel as R G B A
./build/src/glottie probe tests/fixtures/circle-stroke.tgs -x 256 -y 256

# Lift the Telegram-oriented size/layer budgets for large Lottie files
./build/src/glottie render big.json --permissive -s 1024
```

`render` writes PNG by default; a `.rgba` or `.raw` output path writes straight
row-major, top-down RGBA bytes instead. `probe` prints `R G B A` in 0–255.

## Use as a library

The public API is plain Vala (and therefore plain C via the generated header):

```vala
using Glottie;

int main (string[] args) {
    Animation animation;
    try {
        animation = Lottie.from_file ("sticker.tgs");
    } catch (GlottieError e) {
        stderr.printf ("cannot load: %s\n", e.message);
        return 1;
    }

    var renderer = new Renderer (animation, 512);
    var frame = renderer.render (0);          // Lottie time, in frames
    uint8[] rgba = frame.to_rgba ();          // straight, top-down RGBA
    uint8[] png = Png.encode_rgba (rgba, frame.width, frame.height);

    FileUtils.set_contents ("frame.png", (string) png, png.length);
    return 0;
}
```

Convenience wrapper:

```vala
var sticker = Sticker.load ("sticker.tgs");
if (sticker != null) {
    var frame = sticker.render (12, 256);
}
```

Lower-level pieces can also be used on their own: `Json` for parsing, `Inflate` for gzip,
`Painter` for path flattening/stroking, `Rasterizer` for coverage, `Png` for encoding, and
`Checksum` for content hashes.

## Safety budgets

Telegram stickers are small, so `glottie` refuses anything that looks like a decompression bomb
or a pathological scene **before** the animation model is built:

| Limit | Default |
| --- | --- |
| Packed `.tgs` size | 64 KiB |
| Expanded JSON | 1 MiB |
| Canvas side | 1536 px |
| Frames | 600 |
| Frame rate | 360 fps |
| Duration | 9 s |
| Layers | 2 000 |
| Shapes | 20 000 |
| Comp nesting | 8 |

`LottieLimits.permissive()` raises the size and count caps for trusted large Lottie files.
The parser also walks the tree to reject repeaters, image/text layers, image assets and
expression strings up front.

## How it is put together

| File | Responsibility |
| --- | --- |
| `src/json.vala` | Allocation-conscious JSON parser |
| `src/inflate.vala` | gzip / DEFLATE decompressor with output caps |
| `src/checksum.vala` | CRC-32, Adler-32 and FNV-1a content hash |
| `src/model.vala` | Animation model, keyframes, bezier easing, paths |
| `src/parser.vala` | Lottie JSON → model, validation, `LottieLimits` |
| `src/painter.vala` | Bezier flattening, stroking, dashing, trim paths |
| `src/raster.vala` | Frame buffer and scanline coverage rasterizer |
| `src/renderer.vala` | Comps, transforms, masks, mattes, compositing |
| `src/png.vala` | PNG container + zlib stream writer |
| `src/meta.vala` | `meta.stickerPack` reader |
| `src/main.vala` | `glottie` CLI |

Rendering is intentionally CPU-only: 16 vertical subsamples per pixel row plus exact
horizontal span coverage. That is more than enough for 512 px stickers and keeps the
code portable and easy to audit.

## Tests

The test suite covers the JSON parser, inflater, metadata and full renders against
fixtures in `tests/fixtures/` (squares, strokes, gradients, precomps, animated scenes,
packed stickers and rejection cases):

```sh
meson test -C build --print-errorlogs
```

## Status

`glottie` targets the subset of Lottie that Telegram stickers actually use. It is a renderer,
not an authoring tool, and it does not attempt pixel-perfect parity with the official
`lottie-web` renderer. Contributions that shrink the gap — or the code — are welcome.

## License

MIT. See [LICENSE](LICENSE).

Not affiliated with Airbnb, LottieFiles or Telegram. Lottie is an open format; this is an
independent implementation.
