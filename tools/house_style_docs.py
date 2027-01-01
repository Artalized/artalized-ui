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
"""The documentation output of the house style, and the checks on what the documents say by hand.

A value a document shows in a table is generated, between a "house-style:NAME" and a "/house-style"
comment. A value inside a sentence stays hand-written and is checked instead: `problems` lists every
sentence that no longer says what the source holds, and every colour the source does not have.
"""

from __future__ import annotations

import re

from house_style_source import THEMES, kebab, number, token_leaves

STYLE_GUIDE = "doc/house-style.md"
SPECIMEN = "doc/assets/house-style.html"
README = "house-style/README.md"

_REGION = re.compile(
    r"(?P<open>[ \t]*(?:<!--|/\*) house-style:(?P<name>[a-z-]+) (?:-->|\*/)\n)"
    r"(?P<body>.*?)"
    r"(?P<close>[ \t]*(?:<!--|/\*) /house-style (?:-->|\*/))",
    re.DOTALL,
)
_HEX = re.compile(r"#[0-9A-Fa-f]{6}\b")

# Accent candidates the documents show as rejected, so they are not in the source.
_REJECTED_COLORS = {
    "#8B93FF",  # periwinkle
    *("#DCD3C8", "#5C5347"),  # bone
    *("#E7E9EE", "#FFFFFF", "#0E1014", "#14171C", "#0A0C0F", "#F6F7F9"),  # monochrome, and its grounds
}

# A row of the status tables: the states, their fills and their text tint (none: textMuted).
_STATUS_ROWS = (
    ("running", ("running",), "runningText"),
    ("succeeded", ("succeeded",), "succeededText"),
    ("failed", ("failed",), "failedText"),
    ("waiting, paused", ("waitingForHuman", "paused"), "waitingText"),
    ("skipped, cancelled", ("skipped", "cancelled"), None),
    ("recovering", ("recovering",), "recoveringText"),
)
_RAMP = ("chrome", "canvas", "surface", "card", "raised", "line", "lineStrong", "text", "textMuted", "textFaint")
_ACCENT = ("accent", "accentText", "onAccent")


def render(source: dict, document: str, text: str) -> str:
    """The document with every generated region rewritten from the source."""
    regions = _REGIONS[document]
    found = [match["name"] for match in _REGION.finditer(text)]
    if sorted(found) != sorted(regions):
        raise ValueError(f"{document}: generated regions are {sorted(found)}, expected {sorted(regions)}")
    return _REGION.sub(lambda match: match["open"] + regions[match["name"]](source) + match["close"], text)


def problems(source: dict, document: str, text: str) -> list[str]:
    """What the hand-written part of a document says that the source does not."""
    by_hand = " ".join(_REGION.sub("", text).split())
    found = [f"{document}: does not say {fact!r}" for fact in _FACTS[document](source) if fact not in by_hand]
    known = _REJECTED_COLORS | {
        token[key][:7]
        for token in token_leaves(source).values()
        for key in (*THEMES, "value")
        if _is_color(token.get(key))
    }
    found += [
        f"{document}: {color} is not a colour of the source"
        for color in sorted(set(_HEX.findall(by_hand)))
        if color.upper() not in known
    ]
    return found


def _is_color(value: object) -> bool:
    return isinstance(value, str) and value.startswith("#")


def _luminance(color: str) -> float:
    channels = (int(color[start : start + 2], 16) / 255 for start in (1, 3, 5))
    red, green, blue = (c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels)
    return 0.2126 * red + 0.7152 * green + 0.0722 * blue


def _contrast(first: str, second: str) -> str:
    low, high = sorted((_luminance(first), _luminance(second)))
    return f"{(high + 0.05) / (low + 0.05):.1f}"


def _unique(values: list[str]) -> list[str]:
    return list(dict.fromkeys(values))


def _values(source: dict, group: str, names: tuple[str, ...], between: str = ", ") -> str:
    return between.join(number(source[group]["tokens"][name]["value"]) for name in names)


def _table(header: tuple[str, ...], rows: list[tuple[str, ...]]) -> str:
    lines = [header, tuple("---" for _ in header), *rows]
    return "\n" + "".join("| " + " | ".join(line) + " |\n" for line in lines).replace("| --- ", "|---").replace(
        "|--- |", "|---|"
    ) + "\n"


def _themed_rows(tokens: dict, names, code_name: bool = True) -> list[tuple[str, ...]]:
    rows = []
    for name in names:
        token = tokens[name]
        label = f"`{name}`" if code_name else token.get("label", name)
        role = f" ({token['role']})" if "role" in token else ""
        rows.append((label + role, f"`{token['dark']}`", f"`{token['light']}`"))
    return rows


def _color_table(group: str, names: tuple[str, ...] | None = None):
    def region(source: dict) -> str:
        tokens = source["color"][group]["tokens"]
        by_kind = group == "kind"
        rows = _themed_rows(tokens, names or tokens, code_name=not by_kind)
        return _table(("Kind" if by_kind else "Token", "Dark", "Light"), rows)

    return region


def _status_cells(source: dict, theme: str, states: tuple[str, ...], tint: str | None) -> tuple[list[str], str, str]:
    """The fills of a status row, the contrast of the first on the card, and the text tint."""
    status = source["color"]["status"]["tokens"]
    fills = _unique([status[state][theme] for state in states])
    card = source["color"]["ramp"]["tokens"]["card"][theme]
    return fills, _contrast(fills[0], card), status[tint][theme] if tint else "textMuted"


def _status_table(source: dict) -> str:
    rows = []
    for label, states, tint in _STATUS_ROWS:
        cells = [label]
        for theme in THEMES:
            fills, contrast, text = _status_cells(source, theme, states, tint)
            cells += [", ".join(f"`{fill}`" for fill in fills), contrast, f"`{text}`"]
        rows.append(tuple(cells))
    header = ("State", "Dark fill", "On card", "Dark text tint", "Light fill", "On card", "Light text tint")
    return _table(header, rows)


def _type_words(source: dict, name: str) -> str:
    """A style in words: IBM Plex Sans 400 / 13."""
    token = source["type"]["tokens"][name]
    weight = f" {token['weight']}" if "weight" in token else ""
    words = f"{source['face']['tokens'][token['face']]['value']}{weight} / {number(token['size'])}"
    if "letterSpacing" in token:
        words += f", tracked {number(token['letterSpacing'])}"
    if token.get("uppercase"):
        words += ", uppercase"
    if "lineHeight" in token:
        words += f", {number(token['lineHeight'])} line height"
    return words


def _type_table(source: dict) -> str:
    rows = [
        (name + (f" ({token['role']})" if "role" in token else ""), _type_words(source, name))
        for name, token in source["type"]["tokens"].items()
    ]
    return _table(("Role", "Face and size"), rows)


def _density_rows(source: dict) -> list[tuple[str, str]]:
    bars = _values(source, "space", ("tabBarHeight", "toolbarHeight", "statusBarHeight"))
    radii = _values(source, "radius", ("badge", "control", "card", "phoneCard"))
    levels = _values(source, "elevation", ("flat", "raised", "overlay", "dialog"))
    rows = _values(source, "space", ("listRowHeightDesktop", "listRowHeightPhone"), " and ")
    controls = _values(source, "space", ("controlHeightDesktop", "controlHeightPhone"), " and ")
    return [
        ("Spacing scale", _values(source, "space", ("xxs", "xs", "sm", "md", "lg", "xl", "xxl"))),
        ("Rail, sidebar", _values(source, "space", ("railWidth", "sidebarWidth"))),
        ("Tab bar, toolbar, status bar", bars),
        ("Row and control height (desktop / phone)", f"{rows}, {controls}"),
        ("Radius: badge, control, card, phone card", radii),
        ("Elevation: flat, raised, overlay, dialog", levels),
    ]


def _icon_table(source: dict) -> str:
    rows = [(token.get("label", name), f"`Icons.{token['value']}`") for name, token in source["icon"]["tokens"].items()]
    return _table(("Concept", "Icon"), rows)


def _specimen_accent_swatch(source: dict) -> str:
    ramp = source["color"]["ramp"]["tokens"]
    fill, text = ramp["accent"]["dark"], ramp["accentText"]["light"]
    return (
        f'        <div class="sw"><i style="background:{fill};color:{ramp["onAccent"]["dark"]}">{fill}</i>'
        f'<i style="background:{ramp["canvas"]["light"]};color:{text}">{text} text</i></div>\n'
    )


def _specimen_accent_script(source: dict) -> str:
    ramp = source["color"]["ramp"]["tokens"]
    themes = ", ".join(
        f"{theme}: {{ " + ", ".join(f"{name}: '{ramp[name][theme]}'" for name in _ACCENT) + " }" for theme in THEMES
    )
    raised = ", ".join(f"{theme}: '{ramp['raised'][theme]}'" for theme in THEMES)
    return f"    var SHIPPED = {{ {themes} }};\n    var RAISED = {{ {raised} }};\n"


def _specimen_status(theme: str):
    def region(source: dict) -> str:
        lines = []
        for label, states, tint in _STATUS_ROWS:
            fills, contrast, text = _status_cells(source, theme, states, tint)
            lines.append(
                f'          <tr><td>{label}</td><td class="hex">{", ".join(fills)}</td>'
                f'<td class="num">{contrast}</td><td class="hex">{text}</td></tr>\n'
            )
        return "".join(lines)

    return region


def _specimen_ramp(theme: str):
    def region(source: dict) -> str:
        tokens = source["color"]["ramp"]["tokens"]
        return "".join(
            f'          <div class="chip"><div class="c" style="background:{tokens[name][theme]}"></div>'
            f'<div class="m"><b>{name}</b><span class="hex">{tokens[name][theme]}</span></div></div>\n'
            for name in _RAMP
        )

    return region


def _specimen_type(source: dict) -> str:
    samples = {
        "narration": "Reading the plan and drafting three tasks",
        "body": "Rows, inspector values and dialog copy sit at the base size.",
        "label": "Tabs, buttons, breadcrumbs",
        "sectionLabel": "Pipelines",
        "identifier": "shared-context-base / run 8f3c",
        "caption": "Badges, metadata, timestamps",
        "code": "id: shared-context-base",
    }
    return "".join(
        f'        <div class="l"><small>{name}, {_type_words(source, name)}</small>'
        f'<span class="t-{kebab(name)}">{sample}</span></div>\n'
        for name, sample in samples.items()
    )


def _specimen_density(source: dict) -> str:
    return "".join(
        f'          <tr><td>{label}</td><td class="num">{value}</td></tr>\n' for label, value in _density_rows(source)
    )


_REGIONS = {
    STYLE_GUIDE: {
        "accent": _color_table("ramp", _ACCENT),
        "ramp": _color_table("ramp", _RAMP),
        "status": _status_table,
        "code": _color_table("code"),
        "kind": _color_table("kind"),
        "type": _type_table,
        "density": lambda source: _table(("Token", "Value"), _density_rows(source)),
        "icon": _icon_table,
    },
    SPECIMEN: {
        "accent-swatch": _specimen_accent_swatch,
        "accent-script": _specimen_accent_script,
        "status-dark": _specimen_status("dark"),
        "status-light": _specimen_status("light"),
        "ramp-dark": _specimen_ramp("dark"),
        "ramp-light": _specimen_ramp("light"),
        "type": _specimen_type,
        "density": _specimen_density,
    },
    README: {},
}


def _style_guide_facts(source: dict) -> list[str]:
    def value(path: str) -> str:
        return number(token_leaves(source)[path]["value"])

    size = {name: number(token["size"]) for name, token in source["type"]["tokens"].items()}
    tint = number(round(source["opacity"]["tokens"]["interactiveTint"]["value"] * 100, 4))
    shimmer = number(source["motion"]["tokens"]["shimmer"]["value"] / 1000)
    return [
        f"Pressed uses a {tint} percent accent tint",
        f"rendered as a {value('stroke.nodeOutline')}px full outline",
        f"{size['sectionLabel']} -> `sectionLabel`, {size['identifier']} -> `identifier`, {size['label']} -> `label`",
        f"{size['body']} -> `body`, {size['narration']} -> `narration`, "
        f"{value('brand.signInTagline')} / {value('brand.signInWordmark')} -> `AppBrandScale`",
        f"Icon sizes are {value('iconSize.row')} in rows, tabs and badges; {value('iconSize.rail')} in the rail and "
        f"node headers; {value('iconSize.emptyState')} only in empty states",
        f"{value('motion.hover')} ms for hover and pressed, {value('motion.panel')} ms for panels and tab switches, "
        f"both ease-out; skeleton shimmer at {shimmer} s",
        f"Square size is {value('brand.wordmarkBoxSize')} em, corner radius {value('brand.wordmarkBoxRadius')} em, "
        f"outline {value('brand.wordmarkOutline')} em",
        f"`BrandWordmark(fontSize: {value('brand.signInWordmark')})`",
        f"at the full {value('brand.signInWordmark')}px",
        f"{source['face']['tokens']['mono']['value']}, {value('brand.signInTagline')}px, "
        f"{value('brand.signInTaglineLetterSpacing')}em letter-spacing, "
        f"{value('brand.signInTaglineHeight')} line-height",
        f"A {value('stroke.focusRing')} px accent outline at {value('stroke.focusRingOffset')} px offset",
    ]


def _specimen_facts(source: dict) -> list[str]:
    tint = number(round(source["opacity"]["tokens"]["interactiveTint"]["value"] * 100, 4))
    return [f"pressed uses a {tint} percent accent tint"]


def _readme_facts(source: dict) -> list[str]:
    """The licence statement of the published artifact."""
    faces = source["face"]["tokens"].values()
    return [source["licence"], *(f"{face['value']}]({face['source']}), {face['licence']}" for face in faces)]


_FACTS = {STYLE_GUIDE: _style_guide_facts, SPECIMEN: _specimen_facts, README: _readme_facts}
