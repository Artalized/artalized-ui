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

import '../models/hitl_draft.dart';
import '../theme/app_tokens.dart';

// Renders a [FileDraft] as a path header followed by scrollable monospace
// file content (AC-004).
class DraftFileRenderer extends StatelessWidget {
  static const contentKey = Key('draft-file-renderer');

  const DraftFileRenderer({super.key, required this.draft});

  final FileDraft draft;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: tokens.colors.raised,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.insert_drive_file_outlined,
                  size: 14,
                  color: tokens.colors.textMuted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: SelectableText(
                    draft.path,
                    style: AppTypeScale.identifier.copyWith(
                      fontWeight: FontWeight.w600,
                      color: tokens.colors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: contentKey,
            padding: const EdgeInsets.all(AppSpacing.md),
            child: SelectableText(
              draft.content ?? '',
              style: AppTypeScale.code.copyWith(color: tokens.colors.text),
            ),
          ),
        ),
      ],
    );
  }
}
