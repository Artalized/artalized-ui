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

import '../../models/pipeline_run.dart';
import '../../theme/app_tokens.dart';

// REQ-PLATFORM-075 AC 4: why a run refused to start, one row per validation
// error with the remedy that fixes it. The remedy is the server's persisted
// `validation_errors[].remedy`, never parsed out of `failure_reason`; a legacy
// row that carries none shows its failure reason verbatim instead, so a
// refused run never renders an empty canvas.
class MonitorValidationErrorsPanel extends StatelessWidget {
  const MonitorValidationErrorsPanel({
    super.key,
    required this.run,
    required this.rowKey,
  });

  /// Whether [run] is one the engine refused at startup validation.
  static bool appliesTo(PipelineRun? run) =>
      run != null && run.failureKind == 'configuration_error';

  final PipelineRun run;

  /// The key of the row for the error at an index; the panel's owner defines
  /// it so tests address a row without reaching into this widget.
  final Key Function(int index) rowKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = context.tokens.colors;
    final errors = run.validationErrors;
    final fallbackReason = run.failureReason;
    return Material(
      color: colors.card,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pipeline refused to start',
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            for (var i = 0; i < errors.length; i++)
              Padding(
                key: rowKey(i),
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: _ErrorRow(error: errors[i]),
              ),
            if (errors.isEmpty &&
                fallbackReason != null &&
                fallbackReason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: SelectableText(
                  fallbackReason,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const _ErrorRow({required this.error});

  final StartupValidationError error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          error.reason,
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurface),
        ),
        if (error.remedy.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: SelectableText(
              error.remedy,
              style: theme.textTheme.bodySmall?.copyWith(
                // accent: the remedy is the action that fixes the refusal
                color: context.tokens.colors.accentText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}
