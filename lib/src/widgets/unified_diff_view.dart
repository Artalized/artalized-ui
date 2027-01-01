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

import '../editor/fix_helper_diff.dart';
import '../theme/app_tokens.dart';

/// The lines of a proposed change, added and removed lines marked by sign and
/// colour. Shared by the editor's fix helper and the run monitor's.
class UnifiedDiffView extends StatelessWidget {
  const UnifiedDiffView({super.key, required this.lines});

  final List<DiffLine> lines;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = context.tokens.status;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      color: scheme.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            Text(
              switch (line.kind) {
                DiffLineKind.added => '+ ${line.text}',
                DiffLineKind.removed => '- ${line.text}',
                DiffLineKind.hunk => line.text,
                DiffLineKind.context => '  ${line.text}',
              },
              style: AppTypeScale.code.copyWith(
                color: switch (line.kind) {
                  DiffLineKind.added => status.succeededText,
                  DiffLineKind.removed => status.failedText,
                  _ => scheme.onSurfaceVariant,
                },
              ),
            ),
        ],
      ),
    );
  }
}
