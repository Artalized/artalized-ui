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
import 'draft_file_renderer.dart';
import 'draft_json_blob_renderer.dart';
import 'draft_variables_renderer.dart';

// Renders the current draft for a paused HITL node inside [_NodeDetailPane].
//
// When [draft] is null (no draft published yet), shows a muted placeholder
// per AC-003. When [draft] is non-null, dispatches to the appropriate renderer
// based on the discriminated [HitlDraft] type (AC-004):
//   [VariablesDraft]  → [DraftVariablesRenderer]
//   [FileDraft]       → [DraftFileRenderer]
//   [JsonBlobDraft]   → [DraftJsonBlobRenderer]
//
// The panel sits inside a [ConstrainedBox] in [_buildHitlContent] and has a
// thin label row so the user always knows what they are looking at.
class DraftOutputPanel extends StatelessWidget {
  static const panelKey = Key('draft-output-panel');
  static const placeholderKey = Key('draft-output-placeholder');

  const DraftOutputPanel({super.key, this.draft});

  final HitlDraft? draft;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      key: panelKey,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.dividerColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(
            color: context.tokens.colors.raised,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xxs,
              ),
              child: Text(
                'Draft output',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
          Flexible(
            child: draft == null
                ? _buildPlaceholder(context)
                : _buildRenderer(draft!),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceholder(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(
            Icons.hourglass_empty_outlined,
            size: 14,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            key: placeholderKey,
            'Awaiting draft from agent',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRenderer(HitlDraft draft) {
    return switch (draft) {
      VariablesDraft() => DraftVariablesRenderer(draft: draft),
      FileDraft() => DraftFileRenderer(draft: draft),
      JsonBlobDraft() => DraftJsonBlobRenderer(draft: draft),
    };
  }
}
