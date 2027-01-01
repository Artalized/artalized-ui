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
import 'package:provider/provider.dart';

import '../config/server_config.dart';
import '../connection/connection_controller.dart';
import '../connection/connection_status.dart';
import '../theme/app_tokens.dart';
import 'workbench_activity_controller.dart';

// REQ-UI-082 AC-004: the shell's status bar -- seven live values, each read
// with `context.watch` (never `context.read`/a one-shot snapshot) so every
// one updates without a manual refresh, per the AC's own wording. Every
// value is backed by a `ChangeNotifier` that already polls or pushes on its
// own (`ConnectionController`, `RunningPipelinesController`,
// `IncidentsController` via `WorkbenchActivityController`); this widget
// introduces no timer or poll of its own (the requirement's recorded
// refinement default).
class WorkbenchStatusBar extends StatelessWidget {
  const WorkbenchStatusBar({super.key});

  static const connectionKey = Key('workbench-status-connection');
  static const serverAddressKey = Key('workbench-status-server-address');
  static const activeRunCountKey = Key('workbench-status-active-runs');
  static const openIncidentCountKey = Key('workbench-status-open-incidents');
  static const unreadThreadCountKey = Key('workbench-status-unread-threads');
  static const waitingForYouCountKey = Key('workbench-status-waiting-for-you');

  /// REQ-UI-099 AC-007: the visible word beside each count.
  static Key labelKey(String label) => Key('workbench-status-label-$label');

  @override
  Widget build(BuildContext context) {
    final connection = context.watch<ConnectionController>();
    final serverUrl = context.watch<ServerConfig>().url;
    final activity = context.watch<WorkbenchActivityController>();
    final theme = Theme.of(context);

    // REQ-UI-132: the two groups share one line while they fit. Otherwise the
    // counts move to a further line, so the bar grows rather than overflowing
    // at narrow widths or large text scales.
    return Container(
      constraints: BoxConstraints(minHeight: context.chromeHeight(24)),
      width: double.infinity,
      color: context.tokens.colors.chrome,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        runAlignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.lg,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _connectionIcon(connection.status),
                size: 14,
                color: _connectionColor(context.tokens, connection.status),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                connection.status.label,
                key: connectionKey,
                style: theme.textTheme.labelSmall,
              ),
              const SizedBox(width: AppSpacing.lg),
              Flexible(
                child: Text(
                  serverUrl,
                  key: serverAddressKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // REQ-UI-090 AC-004: the server address is informational,
                  // not a selection or a status -- muted text rather than
                  // accent.
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: context.tokens.colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.lg,
            children: [
              _StatusItem(
                valueKey: activeRunCountKey,
                icon: Icons.play_circle_outline,
                label: 'Runs',
                count: activity.activeRunCount,
              ),
              _StatusItem(
                valueKey: openIncidentCountKey,
                icon: Icons.report_gmailerrorred_outlined,
                label: 'Incidents',
                count: activity.openIncidentCount,
              ),
              _StatusItem(
                valueKey: unreadThreadCountKey,
                icon: Icons.forum_outlined,
                label: 'Threads',
                count: activity.unreadThreadCount,
              ),
              _StatusItem(
                valueKey: waitingForYouCountKey,
                icon: Icons.pan_tool_outlined,
                label: 'Needs you',
                count: activity.waitingForYouCount,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Same vocabulary as `ConnectionStatusBanner` (wording and color intent)
  // so the two surfaces never disagree about what a status means.
  IconData _connectionIcon(ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.connecting:
        return Icons.sync;
      case ConnectionStatus.connected:
        return Icons.check_circle;
      case ConnectionStatus.disconnected:
      case ConnectionStatus.unreachable:
        return Icons.error_outline;
    }
  }

  // REQ-UI-090 AC-004: connection state is a status, not a selection or a
  // primary action, so it is painted from the status palette rather than
  // the accent -- `connected` reads as `succeeded` green, matching
  // `ConnectionStatusBanner`'s vocabulary.
  Color _connectionColor(AppTokens tokens, ConnectionStatus status) {
    switch (status) {
      case ConnectionStatus.connected:
        return tokens.status.succeeded;
      case ConnectionStatus.connecting:
        return tokens.colors.textMuted;
      case ConnectionStatus.disconnected:
      case ConnectionStatus.unreachable:
        return tokens.status.failed;
    }
  }
}

// `valueKey` sits on the count [Text] itself, not on this wrapper -- tests
// address the value directly (`tester.widget<Text>(find.byKey(...)).data`)
// without needing this private class name.
class _StatusItem extends StatelessWidget {
  const _StatusItem({
    required this.valueKey,
    required this.icon,
    required this.label,
    required this.count,
  });

  final Key valueKey;
  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return Tooltip(
      message: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14),
          const SizedBox(width: AppSpacing.xs),
          Text('$count', key: valueKey, style: style),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            key: WorkbenchStatusBar.labelKey(label),
            style: style?.copyWith(color: context.tokens.colors.textMuted),
          ),
        ],
      ),
    );
  }
}
