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

import 'dart:math' as math;

import 'package:flutter/material.dart';

// WCAG 2.1 relative-luminance / contrast-ratio helpers (REQ-UI-081 AC-004).
// No such helper existed anywhere in ui/lib, ui/test or ui/integration_test
// before this file — every AA check in the token module and its tests is
// built on these three functions so the ratio math is defined exactly once.

// Linearizes one sRGB channel (already 0..1, per Flutter 3.11+'s
// Color.r/.g/.b) per the WCAG 2.1 formula.
double _linearizeChannel(double channel) => channel <= 0.03928
    ? channel / 12.92
    : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

/// The WCAG 2.1 relative luminance of [color], in `0..1`.
///
/// Flutter 3.11+'s [Color.r]/[Color.g]/[Color.b] are already floating-point
/// values in `0..1` — this must NOT divide by 255.
double relativeLuminance(Color color) {
  final r = _linearizeChannel(color.r);
  final g = _linearizeChannel(color.g);
  final b = _linearizeChannel(color.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// The WCAG 2.1 contrast ratio between [foreground] and [background], in
/// `1..21`.
///
/// When [foreground] carries alpha (several call sites use
/// `withValues(alpha: ...)`), it is first composited over [background] with
/// [Color.alphaBlend] so translucent text is judged by what actually reaches
/// the eye, not by its unblended channel values.
double contrastRatio(Color foreground, Color background) {
  final blended = foreground.a < 1.0
      ? Color.alphaBlend(foreground, background)
      : foreground;
  final foregroundLuminance = relativeLuminance(blended);
  final backgroundLuminance = relativeLuminance(background);
  final lighter = math.max(foregroundLuminance, backgroundLuminance);
  final darker = math.min(foregroundLuminance, backgroundLuminance);
  return (lighter + 0.05) / (darker + 0.05);
}

/// Whether [foreground] on [background] meets the WCAG AA threshold for body
/// text and labels (4.5:1).
bool meetsWcagAa(Color foreground, Color background) =>
    contrastRatio(foreground, background) >= 4.5;
