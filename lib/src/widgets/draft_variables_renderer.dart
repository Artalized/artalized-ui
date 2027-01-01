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

// Renders a [VariablesDraft] as a two-column key | value table (AC-004).
class DraftVariablesRenderer extends StatelessWidget {
  static const contentKey = Key('draft-variables-renderer');

  const DraftVariablesRenderer({super.key, required this.draft});

  final VariablesDraft draft;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final entries = draft.variables.entries.toList(growable: false);

    return SingleChildScrollView(
      key: contentKey,
      child: Table(
        columnWidths: const {
          0: IntrinsicColumnWidth(),
          1: FlexColumnWidth(),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        children: [
          for (int i = 0; i < entries.length; i++)
            TableRow(
              decoration: BoxDecoration(
                color: i.isEven ? tokens.colors.surface : tokens.colors.card,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  child: Text(
                    entries[i].key,
                    style: AppTypeScale.identifier.copyWith(
                      color: tokens.code.key,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  child: SelectableText(
                    entries[i].value,
                    style: AppTypeScale.code.copyWith(
                      color: tokens.colors.text,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
