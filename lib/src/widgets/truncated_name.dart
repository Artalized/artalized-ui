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

// REQ-UI-098 AC-006: one truncating-name widget for run and pipeline names,
// which previously either overflowed or rolled their own ellipsis handling ad
// hoc.
class TruncatedName extends StatelessWidget {
  const TruncatedName(
    this.name, {
    super.key,
    this.style,
    this.maxWidth,
    this.showTooltip = true,
  });

  final String name;
  final TextStyle? style;

  /// Optional width cap; when null the widget takes whatever width its
  /// parent gives it and only ellipsizes if that space is insufficient.
  final double? maxWidth;

  /// `_TabChip` already wraps itself in a `Tooltip`, so a nested
  /// `TruncatedName` there sets this false to avoid double tooltips.
  final bool showTooltip;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      softWrap: false,
    );

    final constrained = maxWidth == null
        ? text
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth!),
            child: text,
          );

    if (!showTooltip) {
      return constrained;
    }

    return Tooltip(message: name, child: constrained);
  }
}
