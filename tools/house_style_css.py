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
"""The CSS output of the house style: custom properties for both themes."""

from __future__ import annotations

from house_style_source import kebab, number

_HEADER = """\
/*
 * Artalized house style, version {version}. Copyright 2026 Dennis Logghe.
 * SPDX-License-Identifier: {licence}
 *
 * GENERATED from house-style/tokens.json by tools/house_style.py. Do not edit.
 *
 * Dark is the default and light follows the reader's system setting. data-theme="dark" or
 * data-theme="light" on the root, or on any element, fixes the theme from there down.
 */
"""
# The prefix of each themed palette; the ramp's names stand on their own.
_COLOR_PREFIXES = (("ramp", ""), ("status", "status-"), ("code", "code-"), ("kind", "kind-"))
# Group, property prefix and unit of the plain numbers.
_NUMBERS = (
    ("space", "space", "px"),
    ("breakpoint", "breakpoint", "px"),
    ("radius", "radius", "px"),
    ("elevation", "elevation", ""),
    ("stroke", "stroke", "px"),
    ("opacity", "opacity", ""),
    ("iconSize", "icon-size", "px"),
    ("motion", "motion", "ms"),
    ("brand", "brand", ""),
)
# Brand values that are font sizes; the others are factors of one.
_BRAND_PIXELS = ("wordmarkDefault", "signInWordmark", "signInTagline")


def render(source: dict) -> str:
    header = _HEADER.format(version=source["version"], licence=source["licence"])
    dark, light = (["color-scheme: " + theme + ";", *_theme(source, theme)] for theme in ("dark", "light"))
    return "\n".join(
        [
            header,
            _rule(":root", _shared(source)),
            _rule(':root,\n[data-theme="dark"]', dark),
            "@media (prefers-color-scheme: light) {",
            _rule(':root:not([data-theme="dark"])', light, indent="  ").rstrip("\n"),
            "}",
            "",
            _rule('[data-theme="light"]', light),
        ]
    ).rstrip("\n") + "\n"


def _rule(selector: str, declarations: list[str], indent: str = "") -> str:
    body = "\n".join(f"{indent}  {declaration}" for declaration in declarations)
    return f"{indent}{selector} {{\n{body}\n{indent}}}\n"


def _theme(source: dict, theme: str) -> list[str]:
    return [
        f"--art-{prefix}{kebab(name)}: {token[theme]};"
        for group, prefix in _COLOR_PREFIXES
        for name, token in source["color"][group]["tokens"].items()
    ]


def _shared(source: dict) -> list[str]:
    lines = [
        f"--art-{group}-{kebab(name)}: {token['value']};"
        for group in ("swatch", "qr")
        for name, token in source["color"][group]["tokens"].items()
    ]
    lines += _model_hues(source["modelHue"])
    lines += _faces(source["face"]["tokens"])
    for name, token in source["type"]["tokens"].items():
        lines += _type_style(kebab(name), token)
    for group, prefix, unit in _NUMBERS:
        for name, token in source[group]["tokens"].items():
            suffix = "px" if name in _BRAND_PIXELS else unit
            lines.append(f"--art-{prefix}-{kebab(name)}: {number(token['value'])}{suffix};")
    return lines


def _model_hues(model: dict) -> list[str]:
    saturation = number(round(model["saturation"] * 100, 4))
    return [
        f"--art-model-{index}-{kebab(kind)}: hsl({number(hue)} {saturation}% {number(round(lightness * 100, 4))}%);"
        for index, hue in enumerate(model["hues"], start=1)
        for kind, lightness in model["lightness"].items()
    ]


def _faces(faces: dict) -> list[str]:
    emoji = faces["emoji"]["value"]
    return [
        f'--art-font-{name}: "{face["value"]}", "{emoji}", {face["generic"]};'
        for name, face in faces.items()
        if "generic" in face
    ]


def _type_style(name: str, token: dict) -> list[str]:
    prefix = f"--art-type-{name}"
    return [
        f"{prefix}-family: var(--art-font-{token['face']});",
        f"{prefix}-size: {number(token['size'])}px;",
        f"{prefix}-weight: {token.get('weight', 400)};",
        f"{prefix}-line-height: {number(token['lineHeight']) if 'lineHeight' in token else 'normal'};",
        f"{prefix}-letter-spacing: {number(token['letterSpacing']) + 'px' if 'letterSpacing' in token else 'normal'};",
        f"{prefix}-transform: {'uppercase' if token.get('uppercase') else 'none'};",
    ]
