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

import '../copy/status_labels.dart';
import '../models/pipeline_run.dart';
import '../theme/app_tokens.dart';
import '../theme/status_palette.dart';
import '../theme/status_text.dart';
import '../widgets/relative_time.dart';
import '../widgets/truncated_name.dart';

// REQ-UI-099 AC-002: the one run row every desktop workbench run list
// renders (sidebar, Runs page, start page), so a run reads the same wherever
// it appears. Takes plain values rather than a row model so live runs,
// terminal runs and Needs you items all feed it without adapters.
class WorkbenchRunRow extends StatelessWidget {
  const WorkbenchRunRow({
    super.key,
    required this.status,
    required this.pipelineName,
    required this.runNumber,
    required this.runId,
    required this.startedAt,
    required this.onTap,
    this.detail,
    this.dense = false,
  });

  /// Engine run-status string; rendered through [runStatusLabel].
  final String status;
  final String pipelineName;

  /// Per-pipeline run number; 0 means unknown (synthesized run) and falls
  /// back to the last 8 characters of [runId].
  final int runNumber;
  final String runId;
  final String startedAt;
  final VoidCallback onTap;

  /// Optional second line, e.g. the node a Needs you run is waiting on.
  final String? detail;

  /// Tighter vertical padding for the sidebar.
  final bool dense;

  static Key statusKey(String runId) => Key('workbench-run-row-status-$runId');
  static Key runNumberKey(String runId) =>
      Key('workbench-run-row-number-$runId');

  String get runIdentity =>
      runIdentityLabel(runNumber: runNumber, runId: runId);

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final textTheme = Theme.of(context).textTheme;
    final mutedStyle = textTheme.bodySmall?.copyWith(
      color: tokens.colors.textMuted,
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: dense ? AppSpacing.xs : AppSpacing.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Icon(
                tokens.status.iconForState(runStatusToState(status)),
                size: 16,
                color: tokens.status.forRunStatus(status),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TruncatedName(pipelineName),
                  const SizedBox(height: AppSpacing.xxs),
                  // Wrap, not Row: at the sidebar's minimum width the
                  // timestamp moves to a second line instead of overflowing,
                  // while run number and timestamp keep their fixed text.
                  LayoutBuilder(
                    builder: (context, constraints) => Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth,
                          ),
                          child: Text(
                            runStatusLabel(status),
                            key: statusKey(runId),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.statusTextForRunStatus(status),
                            ),
                          ),
                        ),
                        Text(' · ', style: mutedStyle),
                        Text(
                          runIdentity,
                          key: runNumberKey(runId),
                          maxLines: 1,
                          softWrap: false,
                          style: mutedStyle,
                        ),
                        Text(' · ', style: mutedStyle),
                        RelativeTimestamp(startedAt, style: mutedStyle),
                      ],
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mutedStyle,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
