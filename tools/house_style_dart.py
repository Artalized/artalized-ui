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
"""The Dart output of the house style: one file, the same in the client and in the Dart package."""

from __future__ import annotations

import textwrap

from house_style_source import number

_HEADER = """\
// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// GENERATED from house-style/tokens.json by tools/house_style.py. Do not edit:
// change the source, then run `python3 tools/house_style.py generate`.

import 'package:flutter/material.dart';
"""
_LINE = 80

# The class each themed palette becomes, and whether it needs copyWith.
_PALETTES = (
    ("ramp", "AppColorRamp", True),
    ("status", "StatusPalette", False),
    ("code", "CodePalette", False),
    ("kind", "NodeKindPalette", False),
)
_NUMBER_CLASSES = (
    ("space", "AppSpacing"),
    ("breakpoint", "AppBreakpointWidths"),
    ("elevation", "AppElevation"),
    ("stroke", "AppStroke"),
    ("opacity", "AppOpacity"),
    ("iconSize", "AppIconSize"),
)


def render(source: dict) -> str:
    color = source["color"]
    parts = [_HEADER]
    parts += [_palette(name, color[group], copy_with) for group, name, copy_with in _PALETTES]
    parts.append(_constants("AppSwatchColors", color["swatch"], "Color", _color))
    parts.append(_constants("AppQrColors", color["qr"], "Color", _color))
    parts.append(_model_hues(source["modelHue"]))
    parts += [_constants(name, source[group], "double", number) for group, name in _NUMBER_CLASSES]
    parts.append(_radii(source["radius"]))
    parts.append(_constants("AppMotion", source["motion"], "Duration", lambda ms: f"Duration(milliseconds: {ms})"))
    parts.append(_faces(source["face"]))
    parts.append(_type_scale(source["type"]))
    parts.append(_brand(source["brand"]))
    parts.append(_constants("AppIcons", source["icon"], "IconData", lambda name: f"Icons.{name}"))
    parts.append(_constants("AppStatusIcons", source["statusIcon"], "IconData", lambda name: f"Icons.{name}"))
    return "\n".join(parts)


def _color(value: str) -> str:
    alpha = value[7:] or "FF"
    return f"Color(0x{alpha}{value[1:7]})"


def _doc(text: str | None, indent: int = 0) -> list[str]:
    if not text:
        return []
    prefix = " " * indent + "/// "
    return textwrap.wrap(
        text, _LINE, initial_indent=prefix, subsequent_indent=prefix, break_long_words=False, break_on_hyphens=False
    )


def _class(name: str, description: str, members: list[str]) -> str:
    return "\n".join([*_doc(description), f"class {name} {{", f"  const {name}._();", "", *members, "}", ""])


def _documented(tokens: dict, line) -> list[str]:
    """One member per token; a documented member is set off by a blank line."""
    lines: list[str] = []
    for name, token in tokens.items():
        doc = _doc(token.get("description"), indent=2)
        if doc and lines:
            lines.append("")
        lines += [*doc, line(name, token)]
    return lines


def _double(name: str, token: dict) -> str:
    return f"  static const double {name} = {number(token['value'])};"


def _constants(name: str, group: dict, dart_type: str, literal) -> str:
    def line(token_name: str, token: dict) -> str:
        return f"  static const {dart_type} {token_name} = {literal(token['value'])};"

    return _class(name, group["description"], _documented(group["tokens"], line))


def _palette(name: str, group: dict, copy_with: bool) -> str:
    tokens = group["tokens"]
    lines = [*_doc(group["description"]), f"class {name} {{", f"  const {name}({{"]
    lines += [f"    required this.{token}," for token in tokens]
    lines += ["  });", ""]
    if copy_with:
        lines += [
            "  /// No colour at all, the same in every theme.",
            "  static const Color transparent = Color(0x00000000);",
            "",
        ]
    lines += _documented(tokens, lambda token, _: f"  final Color {token};")
    for theme in ("dark", "light"):
        lines += ["", f"  static const {name} {theme} = {name}("]
        lines += [f"    {token}: {_color(value[theme])}," for token, value in tokens.items()]
        lines.append("  );")
    if copy_with:
        lines += ["", f"  {name} copyWith({{"]
        lines += [f"    Color? {token}," for token in tokens]
        lines.append(f"  }}) => {name}(")
        lines += [f"    {token}: {token} ?? this.{token}," for token in tokens]
        lines.append("  );")
    lines += ["", "  /// Interpolates every colour.", *_lerp_signature(name)]
    for token in tokens:
        lines += _lerp_line(token)
    lines += ["      );", "}", ""]
    return "\n".join(lines)


def _lerp_signature(name: str) -> list[str]:
    signature = f"  static {name} lerp({name} a, {name} b, double t) =>"
    return [signature, f"      {name}("]


def _lerp_line(token: str) -> list[str]:
    line = f"        {token}: Color.lerp(a.{token}, b.{token}, t)!,"
    if len(line) <= _LINE:
        return [line]
    return [
        f"        {token}: Color.lerp(",
        f"          a.{token},",
        f"          b.{token},",
        "          t,",
        "        )!,",
    ]


def _model_hues(model: dict) -> str:
    members = [
        "  /// The hue of each model in turn, in degrees.",
        f"  static const List<double> hues = [{', '.join(number(hue) for hue in model['hues'])}];",
        "",
        f"  static const double saturation = {number(model['saturation'])};",
    ]
    members += [
        f"  static const double {name}Lightness = {number(value)};" for name, value in model["lightness"].items()
    ]
    return _class("AppModelHues", model["description"], members)


def _radii(group: dict) -> str:
    members = _documented(group["tokens"], _double)
    members.append("")
    for name in group["tokens"]:
        members += [
            f"  static const BorderRadius {name}Radius = BorderRadius.all(",
            f"    Radius.circular({name}),",
            "  );",
        ]
    return _class("AppRadius", group["description"], members)


def _faces(group: dict) -> str:
    members = _documented(group["tokens"], lambda name, token: f"  static const String {name} = '{token['value']}';")
    members += ["", "  static const List<String> emojiFallback = [emoji];"]
    return _class("AppTypeFaces", group["description"], members)


def _type_scale(group: dict) -> str:
    def style(name: str, token: dict) -> str:
        lines = [
            f"  static const TextStyle {name} = TextStyle(",
            f"    fontFamily: AppTypeFaces.{token['face']},",
            "    fontFamilyFallback: AppTypeFaces.emojiFallback,",
        ]
        if "weight" in token:
            lines.append(f"    fontWeight: FontWeight.w{token['weight']},")
        lines.append(f"    fontSize: {number(token['size'])},")
        if "letterSpacing" in token:
            lines.append(f"    letterSpacing: {number(token['letterSpacing'])},")
        if "lineHeight" in token:
            lines.append(f"    height: {number(token['lineHeight'])},")
        return "\n".join([*lines, "  );"])

    return _class("AppTypeScale", group["description"], _documented(group["tokens"], style))


def _brand(group: dict) -> str:
    members = _documented(group["tokens"], _double)
    members += [
        "",
        "  /// The sign-in tagline, built from the three values above.",
        "  static const TextStyle signInTaglineStyle = TextStyle(",
        "    fontFamily: AppTypeFaces.mono,",
        "    fontFamilyFallback: AppTypeFaces.emojiFallback,",
        "    fontSize: signInTagline,",
        "    letterSpacing: signInTagline * signInTaglineLetterSpacing,",
        "    height: signInTaglineHeight,",
        "  );",
    ]
    return _class("AppBrandScale", group["description"], members)
