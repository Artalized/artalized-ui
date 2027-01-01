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

// REQ-UI-098 AC-005: one shared error shape -- a human sentence, a Retry
// action, and the raw exception tucked behind a Details affordance -- for
// the load/save error banners that previously interpolated the raw
// exception straight into the message (the old projects screen,
// pipeline_overview_screen.dart, packs_screen.dart, incidents_screen.dart,
// monitor_cockpit_body.dart, editor_test_cases_panel.dart,
// node_thread_view.dart, pipeline_editor_screen.dart's save banner).
// Modeled on [EmptyState]'s static-key convention so adopting screens' own
// integration tests can assert on this widget without inventing new keys.
class ErrorNotice extends StatefulWidget {
  const ErrorNotice({
    super.key,
    required this.message,
    required this.onRetry,
    this.details,
    this.compact = false,
    this.onErrorContainer = false,
  });

  /// Static asset key for the Retry button.
  static const Key retryKey = Key('error-notice-retry');

  /// Static asset key for the Details toggle.
  static const Key detailsKey = Key('error-notice-details');

  /// Static asset key for the revealed raw-details text block.
  static const Key detailsTextKey = Key('error-notice-details-text');

  /// The human-readable sentence describing what failed.
  final String message;

  final VoidCallback onRetry;

  /// The raw exception/error object. When null, no Details affordance is
  /// shown at all. Its text form is not built into the widget tree until
  /// Details is activated.
  final Object? details;

  /// A tighter layout for use inside a constrained row/panel rather than a
  /// full-page banner.
  final bool compact;

  /// Set when the notice sits on the theme's `colorScheme.errorContainer`
  /// surface (e.g. the editor's save-error banner): icon, message, actions
  /// and details then all read in `onErrorContainer`, matching the themed
  /// error banners elsewhere, instead of the neutral-surface colours.
  final bool onErrorContainer;

  @override
  State<ErrorNotice> createState() => _ErrorNoticeState();
}

class _ErrorNoticeState extends State<ErrorNotice> {
  bool _detailsExpanded = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final hasDetails = widget.details != null;
    final containerForeground = widget.onErrorContainer
        ? theme.colorScheme.onErrorContainer
        : null;
    final actionStyle = containerForeground == null
        ? null
        : TextButton.styleFrom(foregroundColor: containerForeground);

    return Padding(
      padding: EdgeInsets.all(widget.compact ? AppSpacing.sm : AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 18,
                color: containerForeground ?? tokens.status.failedText,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  widget.message,
                  style: textTheme.bodySmall?.copyWith(
                    color: containerForeground ?? tokens.colors.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                key: ErrorNotice.retryKey,
                onPressed: widget.onRetry,
                style: actionStyle,
                child: const Text('Retry'),
              ),
              if (hasDetails)
                TextButton(
                  key: ErrorNotice.detailsKey,
                  style: actionStyle,
                  onPressed: () {
                    setState(() => _detailsExpanded = !_detailsExpanded);
                  },
                  child: Text(_detailsExpanded ? 'Hide details' : 'Details'),
                ),
            ],
          ),
          if (hasDetails && _detailsExpanded)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: SelectableText(
                widget.details.toString(),
                key: ErrorNotice.detailsTextKey,
                style: AppTypeScale.identifier.copyWith(
                  color: containerForeground ?? tokens.colors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
