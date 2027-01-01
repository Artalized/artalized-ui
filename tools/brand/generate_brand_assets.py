# Copyright 2026 Dennis Logghe
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Generate the Artalized brand icon assets from the workbench palette spec.

The icon is the split tile: a rounded square whose left half is accent-filled and carries an
on-accent capital A, and whose right half is on-accent filled and carries an accent capital I,
inside an accent outline. The two halves are the two boxed letters of the artALIzed wordmark,
the A filled and the I outlined. Both glyphs are emitted as vector geometry rather than as text so
the assets are reproducible without JetBrains Mono installed, and so the A's counter stays open
at favicon size. The I is the font's slab capital reduced to three rectangles.

The full wordmark is emitted as two SVGs, one per page theme, with every letter converted from the
JetBrains Mono outlines shipped in assets/fonts/ to vector paths, so the file renders the same
where no font is installed (a README image cannot load web fonts). It mirrors
lib/src/widgets/brand_wordmark.dart: the sizes below are that widget's em-relative values.

Outputs land in assets/brand/ and are the single source every platform icon size is generated
from (via flutter_launcher_icons). The script needs Pillow and fontTools; run it with
`uv run --with pillow --with fonttools python tools/brand/generate_brand_assets.py`.
"""

import sys
from dataclasses import dataclass
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from house_style_source import load  # noqa: E402 - path inserted just above

Point = tuple[float, float]

_HOUSE_STYLE = load()
_RAMP = _HOUSE_STYLE["color"]["ramp"]["tokens"]
_BRAND = _HOUSE_STYLE["brand"]["tokens"]

ACCENT_FILL = _RAMP["accent"]["dark"]
ON_ACCENT = _RAMP["onAccent"]["dark"]

SIZE = 1024
MIDDLE = SIZE // 2
CORNER_RADIUS = 215  # 21% of the square, matching the wordmark box.
OUTLINE_WIDTH = 16
SUPERSAMPLE = 4

CAP_TOP = 286.0
CAP_BOTTOM = 738.0
CAP_HEIGHT = CAP_BOTTOM - CAP_TOP
APEX_X = 512.0
HALF_WIDTH = 160.0
LEG_INSET = 68.0
CROSSBAR_TOP = 590.0
CROSSBAR_BOTTOM = 652.0

# The I is drawn as a slab capital: a serif, a stem and a serif, all sized from the cap height.
# The font's own stem is lighter than the A's legs, so the stem ratio is heavier than the font's.
I_SERIF_WIDTH_RATIO = 0.56
I_SERIF_HEIGHT_RATIO = 0.136
I_STEM_WIDTH_RATIO = 0.171


@dataclass(frozen=True)
class TileLayout:
    """Where the glyphs sit and how the tile is cut."""

    glyph_scale: float
    a_center_x: float
    i_center_x: float
    corner_radius: int
    outlined: bool


STANDARD = TileLayout(glyph_scale=0.75, a_center_x=256.0, i_center_x=768.0, corner_radius=CORNER_RADIUS, outlined=True)
# Full-bleed, glyphs pulled toward the centre so they stay inside the maskable safe zone.
MASKABLE = TileLayout(glyph_scale=0.70, a_center_x=320.0, i_center_x=704.0, corner_radius=0, outlined=False)


def _inner_left(y: float) -> float:
    """X of the A's left leg inner edge at height y."""
    return APEX_X - HALF_WIDTH * (y - CAP_TOP) / CAP_HEIGHT + LEG_INSET


def _inner_right(y: float) -> float:
    """X of the A's right leg inner edge at height y."""
    return APEX_X + HALF_WIDTH * (y - CAP_TOP) / CAP_HEIGHT - LEG_INSET


def _counter_apex_y() -> float:
    """Height at which the A's two inner edges meet, closing the counter."""
    return CAP_TOP + LEG_INSET * CAP_HEIGHT / HALF_WIDTH


def _place_a(points: list[Point], layout: TileLayout) -> list[Point]:
    """Scale the A's own coordinates about its centre and move it to the layout's A position."""
    own_center_y = (CAP_TOP + CAP_BOTTOM) / 2
    return [
        (
            layout.a_center_x + (x - APEX_X) * layout.glyph_scale,
            MIDDLE + (y - own_center_y) * layout.glyph_scale,
        )
        for x, y in points
    ]


def a_outline_and_counter(layout: TileLayout) -> tuple[list[Point], list[Point]]:
    """The A as one outline with an open foot, plus the counter an even-odd fill removes.

    The foot between the legs is a notch in the outline rather than a second hole, so no edge of
    the glyph shares the baseline with another and no renderer draws a hairline there.
    """
    outline = [
        (APEX_X, CAP_TOP),
        (APEX_X + HALF_WIDTH, CAP_BOTTOM),
        (_inner_right(CAP_BOTTOM), CAP_BOTTOM),
        (_inner_right(CROSSBAR_BOTTOM), CROSSBAR_BOTTOM),
        (_inner_left(CROSSBAR_BOTTOM), CROSSBAR_BOTTOM),
        (_inner_left(CAP_BOTTOM), CAP_BOTTOM),
        (APEX_X - HALF_WIDTH, CAP_BOTTOM),
    ]
    counter = [
        (APEX_X, _counter_apex_y()),
        (_inner_right(CROSSBAR_TOP), CROSSBAR_TOP),
        (_inner_left(CROSSBAR_TOP), CROSSBAR_TOP),
    ]
    return _place_a(outline, layout), _place_a(counter, layout)


def i_outline(layout: TileLayout) -> list[Point]:
    """The I as a single slab-serif polygon, centred on the layout's I position."""
    cap = CAP_HEIGHT * layout.glyph_scale
    top = MIDDLE - cap / 2
    bottom = MIDDLE + cap / 2
    half_serif = cap * I_SERIF_WIDTH_RATIO / 2
    half_stem = cap * I_STEM_WIDTH_RATIO / 2
    serif_height = cap * I_SERIF_HEIGHT_RATIO
    center = layout.i_center_x
    return [
        (center - half_serif, top),
        (center + half_serif, top),
        (center + half_serif, top + serif_height),
        (center + half_stem, top + serif_height),
        (center + half_stem, bottom - serif_height),
        (center + half_serif, bottom - serif_height),
        (center + half_serif, bottom),
        (center - half_serif, bottom),
        (center - half_serif, bottom - serif_height),
        (center - half_stem, bottom - serif_height),
        (center - half_stem, top + serif_height),
        (center - half_serif, top + serif_height),
    ]


def _path_data(points: list[Point]) -> str:
    head = "M {:.1f} {:.1f}".format(*points[0])
    rest = " ".join("L {:.1f} {:.1f}".format(x, y) for x, y in points[1:])
    return f"{head} {rest} Z"


def _ink_half_path(layout: TileLayout) -> str:
    """The right half of the tile, inset by the outline and rounded on its outer corners."""
    if not layout.outlined:
        return f"M {MIDDLE} 0 H {SIZE} V {SIZE} H {MIDDLE} Z"
    inset = OUTLINE_WIDTH
    radius = layout.corner_radius - OUTLINE_WIDTH
    far = SIZE - inset
    return (
        f"M {MIDDLE} {inset} H {far - radius} A {radius} {radius} 0 0 1 {far} {inset + radius} "
        f"V {far - radius} A {radius} {radius} 0 0 1 {far - radius} {far} H {MIDDLE} Z"
    )


def write_svg(path: Path, layout: TileLayout) -> None:
    outline, counter = a_outline_and_counter(layout)
    a_glyph = f"{_path_data(outline)} {_path_data(counter)}"
    purpose = "standard, rounded" if layout.outlined else "maskable, full-bleed"
    radius = layout.corner_radius
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {SIZE} {SIZE}" width="{SIZE}" height="{SIZE}">
  <title>Artalized</title>
  <desc>Split tile: an accent half with an on-accent A, an on-accent half with an accent I ({purpose}).</desc>
  <rect width="{SIZE}" height="{SIZE}" rx="{radius}" ry="{radius}" fill="{ACCENT_FILL}"/>
  <path d="{_ink_half_path(layout)}" fill="{ON_ACCENT}"/>
  <path d="{a_glyph}" fill="{ON_ACCENT}" fill-rule="evenodd"/>
  <path d="{_path_data(i_outline(layout))}" fill="{ACCENT_FILL}"/>
</svg>
"""
    path.write_text(svg, encoding="utf-8")


def _scaled(points: list[Point]) -> list[Point]:
    return [(x * SUPERSAMPLE, y * SUPERSAMPLE) for x, y in points]


def _ink_half_mask(layout: TileLayout) -> Image.Image:
    """Opaque where the right half of the tile is ink, transparent elsewhere."""
    full = SIZE * SUPERSAMPLE
    mask = Image.new("L", (full, full), 0)
    draw = ImageDraw.Draw(mask)
    if layout.outlined:
        inset = OUTLINE_WIDTH * SUPERSAMPLE
        draw.rounded_rectangle(
            [inset, inset, full - inset - 1, full - inset - 1],
            radius=(layout.corner_radius - OUTLINE_WIDTH) * SUPERSAMPLE,
            fill=255,
        )
        draw.rectangle([0, 0, MIDDLE * SUPERSAMPLE - 1, full], fill=0)
    else:
        draw.rectangle([MIDDLE * SUPERSAMPLE, 0, full, full], fill=255)
    return mask


def write_png(path: Path, layout: TileLayout) -> None:
    full = SIZE * SUPERSAMPLE
    canvas = Image.new("RGBA", (full, full), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)

    box = [0, 0, full - 1, full - 1]
    if layout.corner_radius:
        draw.rounded_rectangle(box, radius=layout.corner_radius * SUPERSAMPLE, fill=ACCENT_FILL)
    else:
        draw.rectangle(box, fill=ACCENT_FILL)

    canvas.paste(Image.new("RGBA", (full, full), ON_ACCENT), (0, 0), _ink_half_mask(layout))

    outline, counter = a_outline_and_counter(layout)
    draw.polygon(_scaled(outline), fill=ON_ACCENT)
    draw.polygon(_scaled(counter), fill=ACCENT_FILL)
    draw.polygon(_scaled(i_outline(layout)), fill=ACCENT_FILL)

    canvas.resize((SIZE, SIZE), Image.LANCZOS).save(path)


# Wordmark geometry, in em units of the wordmark's font size (see BrandWordmark).
WORDMARK_FONT_SIZE = 100.0
WORDMARK_LETTER_SPACING = _BRAND["wordmarkLetterSpacing"]["value"]
WORDMARK_BOX_SIZE = _BRAND["wordmarkBoxSize"]["value"]
WORDMARK_BOX_MARGIN = _BRAND["wordmarkBoxMargin"]["value"]
WORDMARK_BOX_RADIUS = _BRAND["wordmarkBoxRadius"]["value"]
WORDMARK_OUTLINE_WIDTH = _BRAND["wordmarkOutline"]["value"]
# The widget's boxed letters are semibold; the font ships only Regular, so the glyph is thickened.
WORDMARK_BOXED_LETTER_STROKE = 0.03
WORDMARK_PADDING = 4.0
WORDMARK_FONT_PATH = (
    Path(__file__).resolve().parents[2] / "assets" / "fonts" / "JetBrainsMono-Regular.ttf"
)

TEXT_ON_DARK = _RAMP["text"]["dark"]
TEXT_ON_LIGHT = _RAMP["text"]["light"]


class WordmarkTypeface:
    """JetBrains Mono outlines positioned on a baseline, as SVG path data."""

    def __init__(self, font_path: Path, font_size: float) -> None:
        self._font = TTFont(font_path)
        self._glyphs = self._font.getGlyphSet()
        self._codepoints = self._font.getBestCmap()
        self._scale = font_size / self._font["head"].unitsPerEm
        self._font_size = font_size

    def advance(self, character: str) -> float:
        return self._glyphs[self._codepoints[ord(character)]].width * self._scale

    def baseline_offset_in_line(self) -> float:
        """Distance from the top of a line box one font size tall to the baseline.

        The widget sets a line height of 1, so the font's ascent and descent are trimmed evenly
        from both sides of the line.
        """
        metrics = self._font["hhea"]
        ascent = metrics.ascent * self._scale
        descent = -metrics.descent * self._scale
        return ascent + (self._font_size - (ascent + descent)) / 2

    def path(self, character: str, left: float, baseline: float) -> str:
        pen = SVGPathPen(self._glyphs, ntos=lambda value: f"{value:.2f}")
        placement = (self._scale, 0, 0, -self._scale, left, baseline)
        self._glyphs[self._codepoints[ord(character)]].draw(TransformPen(pen, placement))
        return pen.getCommands()


def _boxed_letter_svg(
    typeface: WordmarkTypeface,
    letter: str,
    left: float,
    top: float,
    baseline: float,
    outlined: bool,
) -> str:
    size = WORDMARK_FONT_SIZE
    box = WORDMARK_BOX_SIZE * size
    radius = WORDMARK_BOX_RADIUS * size
    outline = WORDMARK_OUTLINE_WIDTH * size
    spacing = WORDMARK_LETTER_SPACING * size
    glyph_left = left + (box - (typeface.advance(letter) + spacing)) / 2
    glyph_path = typeface.path(letter, glyph_left, baseline)
    stroke = WORDMARK_BOXED_LETTER_STROKE * size
    if outlined:
        half = outline / 2
        square = (
            f'<rect x="{left + half:.2f}" y="{top + half:.2f}" width="{box - outline:.2f}" height="{box - outline:.2f}" '
            f'rx="{radius - half:.2f}" fill="{ON_ACCENT}" stroke="{ACCENT_FILL}" stroke-width="{outline:.2f}"/>'
        )
        ink = ACCENT_FILL
    else:
        square = f'<rect x="{left:.2f}" y="{top:.2f}" width="{box:.2f}" height="{box:.2f}" rx="{radius:.2f}" fill="{ACCENT_FILL}"/>'
        ink = ON_ACCENT
    letter_svg = f'<path d="{glyph_path}" fill="{ink}" stroke="{ink}" stroke-width="{stroke:.2f}" stroke-linejoin="round"/>'
    return f"{square}\n  {letter_svg}"


def wordmark_svg(typeface: WordmarkTypeface, text_color: str) -> str:
    """The artALIzed lockup: plain letters with the A and the I in rounded squares."""
    size = WORDMARK_FONT_SIZE
    spacing = WORDMARK_LETTER_SPACING * size
    box = WORDMARK_BOX_SIZE * size
    margin = WORDMARK_BOX_MARGIN * size
    top = WORDMARK_PADDING
    baseline = top + (box - size) / 2 + typeface.baseline_offset_in_line()

    plain_paths: list[str] = []
    boxed_letters: list[str] = []
    cursor = WORDMARK_PADDING

    def plain_letters(letters: str) -> None:
        nonlocal cursor
        for letter in letters:
            plain_paths.append(f'<path d="{typeface.path(letter, cursor, baseline)}"/>')
            cursor += typeface.advance(letter) + spacing

    def boxed_letter(letter: str, outlined: bool) -> None:
        nonlocal cursor
        cursor += margin
        boxed_letters.append(_boxed_letter_svg(typeface, letter, cursor, top, baseline, outlined))
        cursor += box + margin

    plain_letters("art")
    boxed_letter("A", outlined=False)
    plain_letters("l")
    boxed_letter("I", outlined=True)
    plain_letters("zed")

    width = cursor + WORDMARK_PADDING
    height = box + 2 * WORDMARK_PADDING
    plain_group = "\n    ".join(plain_paths)
    boxed_group = "\n  ".join(boxed_letters)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:.2f} {height:.2f}" width="{width:.2f}" height="{height:.2f}">
  <title>Artalized</title>
  <desc>The artALIzed wordmark: JetBrains Mono letters with the A on an accent square and the I in an accent outline.</desc>
  <g fill="{text_color}">
    {plain_group}
  </g>
  {boxed_group}
</svg>
"""


def write_wordmarks(out: Path) -> None:
    typeface = WordmarkTypeface(WORDMARK_FONT_PATH, WORDMARK_FONT_SIZE)
    (out / "artalized-wordmark-on-dark.svg").write_text(
        wordmark_svg(typeface, TEXT_ON_DARK), encoding="utf-8"
    )
    (out / "artalized-wordmark-on-light.svg").write_text(
        wordmark_svg(typeface, TEXT_ON_LIGHT), encoding="utf-8"
    )


def main() -> None:
    out = Path(__file__).resolve().parents[2] / "assets" / "brand"
    out.mkdir(parents=True, exist_ok=True)
    write_wordmarks(out)
    write_svg(out / "artalized-icon.svg", STANDARD)
    write_svg(out / "artalized-icon-maskable.svg", MASKABLE)
    write_png(out / "artalized-icon-1024.png", STANDARD)
    write_png(out / "artalized-icon-maskable-1024.png", MASKABLE)
    print(f"wrote 6 brand assets to {out}")


if __name__ == "__main__":
    main()
