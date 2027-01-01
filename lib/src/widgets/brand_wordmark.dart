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

import '../theme/app_tokens.dart';

// REQ-UI-088 AC-007 (arch-002): doc/house-style.md's Brand section defines
// the wordmark as a single lockup -- 'artalized' in JetBrains Mono with the
// 'A' and the 'I' set as capitals in rounded squares, so the name reads as
// art-AI-zed. The A sits on an accent-filled square and the I on an
// on-accent square with an accent outline, the same two halves as the app
// icon's split tile. It is not a standalone icon stacked over plain text.
// This widget is the one place that lockup is built, so the sign-in screen
// (and anywhere else the brand mark is needed) renders it identically.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({
    super.key,
    this.fontSize = AppBrandScale.wordmarkDefault,
  });

  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final letterStyle = AppTypeScale.identifier.copyWith(
      fontSize: fontSize,
      fontWeight: FontWeight.w400,
      letterSpacing: fontSize * AppBrandScale.wordmarkLetterSpacing,
      color: tokens.colors.text,
      height: 1,
    );
    final boxSize = fontSize * AppBrandScale.wordmarkBoxSize;
    final boxMargin = fontSize * AppBrandScale.wordmarkBoxMargin;
    final boxRadius = BorderRadius.circular(
      fontSize * AppBrandScale.wordmarkBoxRadius,
    );
    final outlineWidth = fontSize * AppBrandScale.wordmarkOutline;
    // accent: the wordmark's boxed-letter brand mark, not a leak.
    final boxAccent = tokens.colors.accent;
    final boxInk = tokens.colors.onAccent;
    Widget boxedLetter(String letter, {required bool outlined}) => Container(
      width: boxSize,
      height: boxSize,
      margin: EdgeInsets.symmetric(horizontal: boxMargin),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: outlined ? boxInk : boxAccent,
        border: outlined
            ? Border.all(color: boxAccent, width: outlineWidth)
            : null,
        borderRadius: boxRadius,
      ),
      child: Text(
        letter,
        style: letterStyle.copyWith(
          fontWeight: FontWeight.w600,
          color: outlined ? boxAccent : boxInk,
        ),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text('art', style: letterStyle),
        boxedLetter('A', outlined: false),
        Text('l', style: letterStyle),
        boxedLetter('I', outlined: true),
        Text('zed', style: letterStyle),
      ],
    );
  }
}
