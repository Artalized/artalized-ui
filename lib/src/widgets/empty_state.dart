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

// REQ-UI-089 AC-001: one shared empty-state widget with a single primary
// action, adopted at the five list surfaces named by the AC (adoption is
// tasks 05-08; this task only defines the mechanism). [actionLabel] and
// [onAction] are asserted paired so a call site cannot smuggle in a second
// interactive element or leave a dangling label with no handler -- the AC
// says "one primary action" and this widget makes two unrepresentable.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  }) : assert(
          (actionLabel == null) == (onAction == null),
          'actionLabel and onAction must be supplied together, or both '
          'omitted -- an EmptyState has at most one primary action',
        );

  /// Static asset key for the action button, so an adopting screen's
  /// integration test can assert the action exists without knowing the
  /// screen's own key.
  static const Key actionKey = Key('empty-state-action');

  /// Static asset key for the title text.
  static const Key titleKey = Key('empty-state-title');

  final IconData icon;
  final String title;
  final String message;

  /// The primary action's label. Must be supplied together with [onAction],
  /// or both omitted.
  final String? actionLabel;

  /// The primary action's handler. Must be supplied together with
  /// [actionLabel], or both omitted.
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final textTheme = Theme.of(context).textTheme;
    final label = actionLabel;
    final action = onAction;

    // REQ-UI-089 (adoption bug, tasks 05-08): a plain `Center` sizes its
    // child to natural size regardless of the available height, so an
    // adopting screen that ends up squeezed into a short viewport -- e.g.
    // the project overview page's sections rendered under the workbench's
    // expanded bottom panel -- overflows. `SingleChildScrollView` lets the
    // content shrink the viewport instead of overflowing it, while
    // `ConstrainedBox` + `IntrinsicHeight` keep it vertically centred
    // whenever the available height still has room to spare.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight.isFinite
                  ? constraints.maxHeight - 2 * AppSpacing.xl
                  : 0,
            ),
            child: IntrinsicHeight(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 40, color: colors.textFaint),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    title,
                    key: titleKey,
                    textAlign: TextAlign.center,
                    style: textTheme.titleMedium?.copyWith(color: colors.text),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style:
                        textTheme.bodySmall?.copyWith(color: colors.textMuted),
                  ),
                  if (label != null && action != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      key: actionKey,
                      onPressed: action,
                      child: Text(label),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
