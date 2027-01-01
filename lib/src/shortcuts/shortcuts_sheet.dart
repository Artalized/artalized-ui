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

import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'app_shortcuts.dart';

/// Opens the REQ-UI-085 AC-003 shortcuts sheet -- the read-only dialog
/// listing the full [AppShortcuts] catalog, reached with Shift+? from any
/// workbench surface.
Future<void> showShortcutsSheet(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const ShortcutsSheet(),
  );
}

/// REQ-UI-085 AC-003: the read-only shortcuts sheet listing the full
/// [AppShortcuts] catalog grouped by [AppShortcut.surface] -- a modal dialog
/// rather than a persistent panel or a settings page (recorded refinement
/// default), since the catalog is the single source and this is only a view
/// of it.
///
/// Deliberately renders no hand-written row of its own: every row comes
/// from iterating [AppShortcuts.all], enforced by a widget test asserting
/// the rendered row count equals `AppShortcuts.all.length` -- a shortcut
/// added to the catalog later cannot silently fall out of this sheet
/// without that test going red.
class ShortcutsSheet extends StatelessWidget {
  const ShortcutsSheet({super.key});

  static const sheetKey = Key('shortcuts-sheet');

  /// Alias kept for the pre-existing integration coverage (task-09) written
  /// against this dialog's original key name -- [sheetKey] is the name
  /// task-05 specifies and the one new call sites should use.
  static const dialogKey = sheetKey;

  static Key rowKey(String shortcutId) =>
      Key('shortcuts-sheet-row-$shortcutId');

  @override
  Widget build(BuildContext context) {
    final grouped = AppShortcuts.bySurface;
    return AlertDialog(
      key: sheetKey,
      title: const Text('Keyboard shortcuts'),
      actions: [
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: AppTooltips.shortcuts.close,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final surface in grouped.keys) ...[
                Padding(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.md,
                    bottom: AppSpacing.xs,
                  ),
                  child: Text(
                    surface,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final shortcut in grouped[surface]!)
                  Padding(
                    key: rowKey(shortcut.id),
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xxs,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(shortcut.label)),
                        // REQ-UI-100 AC-007: no key hints at compact width.
                        if (!context.isCompact)
                          _KeycapLabel(shortcut.displayLabel),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A small pill rendering one shortcut's [AppShortcut.displayLabel] --
/// styled from `Theme.of(context).colorScheme`, no new colour literal.
class _KeycapLabel extends StatelessWidget {
  const _KeycapLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: context.tokens.colors.raised,
        borderRadius: AppRadius.badgeRadius,
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
      ),
    );
  }
}
