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

import 'package:flutter/material.dart';

import 'house_style.g.dart';

// REQ-PIPELINE-090 AC-003: the token-economics views' own model palette. Hue
// identifies the model (teal for the first, orange for the second, ...) and
// lightness within that hue identifies the token kind (output lightest, then
// cache write, cache read, input darkest), so each visual channel carries one
// meaning. Deliberately not the node-state hues and never purple -- purple is
// refused as a layout accent and the cool end of the wheel is left to node
// kinds. The hues, saturation and lightness are generated from
// `house-style/tokens.json` (REQ-UI-137).
enum TokenKind { output, cacheWrite, cacheRead, input }

@immutable
class ModelHue {
  const ModelHue(this.hue);

  final double hue;

  // Lightness per token kind, lightest first.
  static const Map<TokenKind, double> _lightness = {
    TokenKind.output: AppModelHues.outputLightness,
    TokenKind.cacheWrite: AppModelHues.cacheWriteLightness,
    TokenKind.cacheRead: AppModelHues.cacheReadLightness,
    TokenKind.input: AppModelHues.inputLightness,
  };

  Color shade(TokenKind kind) => HSLColor.fromAHSL(
    1,
    hue,
    AppModelHues.saturation,
    _lightness[kind]!,
  ).toColor();

  // The model's identity colour (used for outlines and labels).
  Color get base => shade(TokenKind.cacheRead);
}

class TokenPalette {
  const TokenPalette._();

  // Cycles once every hue is taken.
  static ModelHue forModelIndex(int index) =>
      ModelHue(AppModelHues.hues[index % AppModelHues.hues.length]);
}
