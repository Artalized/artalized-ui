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

import '../copy/copy_format.dart';
import '../theme/app_tokens.dart';

/// The unread marker of a thread row: its unread message count in a badge,
/// shared by the Threads destination and the run monitor's All threads pane.
class ThreadUnreadBadge extends StatelessWidget {
  const ThreadUnreadBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Semantics(
      label: countLabel(count, 'unread message'),
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(
          minWidth: AppIconSize.rail,
          minHeight: AppIconSize.rail,
        ),
        decoration: BoxDecoration(
          color: tokens.colors.lineStrong,
          borderRadius: AppRadius.badgeRadius,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        // Sized to the count: an `alignment` on the container would make it
        // fill the row it trails.
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            count > 99 ? '99+' : '$count',
            style: AppTypeScale.caption.copyWith(
              color: tokens.colors.text,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
