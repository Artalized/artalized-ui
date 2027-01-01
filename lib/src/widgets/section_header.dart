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

// REQ-UI-081 AC-005: the one caption-label section header shared by every
// screen that needs one. Before this file, three independent
// `_SectionHeader` widgets existed in two shapes: pipeline_overview_screen
// and the old projects screen each carried a byte-for-byte-duplicate tinted band (a
// `Container` filled with `colorScheme.surfaceContainerHighest`, a
// `titleMedium` title, a 70%-opacity `bodySmall` subtitle), while
// pipeline_monitor_screen's own `_SectionHeader` was already the target
// shape this widget generalizes: a bare, uppercase, tracked caption label
// with no background container.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.subtitle});

  final String title;

  // Omitted by pipeline_monitor_screen.dart's call sites; rendered only
  // when supplied.
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final titleText = Text(
      title.toUpperCase(),
      style: AppTypeScale.sectionLabel.copyWith(color: tokens.colors.textMuted),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    // No subtitle: render the bare Text directly, with no Row/Flexible
    // wrapper. pipeline_monitor_screen.dart's call sites (the only ones that
    // omit subtitle) place a SectionHeader as a plain, non-flex child of
    // both Columns and, in one case (the Failure Detail header), a Row
    // alongside a leading icon — a Flexible here would demand a bounded
    // width from that Row, which a non-flex sibling does not receive
    // (RenderFlex's "incoming width constraints are unbounded" failure).
    final content = subtitle == null
        ? titleText
        : Row(
            children: [
              Flexible(child: titleText),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  subtitle!,
                  style: AppTypeScale.label.copyWith(
                    color: tokens.colors.textFaint,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );
    return Padding(
      // The tinted band this header used to paint provided its own visual
      // separation from the section above it; now that it paints nothing,
      // top spacing takes over that job.
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: content,
    );
  }
}
