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

import '../connection/connection_controller.dart';
import '../connection/connection_status.dart';
import '../theme/app_tokens.dart';

class ConnectionStatusBanner extends StatelessWidget {
  const ConnectionStatusBanner({super.key});

  static const bannerKey = Key('connection-status-banner');
  static const statusTextKey = Key('connection-status-text');

  /// REQ-UI-095 AC-002: the banner's background/foreground pair for
  /// [status], extracted so a widget test can measure the `connected`
  /// branch's colours even though [build] never renders it (it returns
  /// `SizedBox.shrink` first) -- the `connected` case is unreachable in the
  /// running app today, but the pair is still gated so a future change that
  /// makes it reachable cannot silently regress its contrast.
  @visibleForTesting
  static ({Color background, Color foreground}) coloursFor(
    ConnectionStatus status,
    ThemeData theme,
  ) {
    final scheme = theme.colorScheme;
    return switch (status) {
      ConnectionStatus.connecting => (
          background: scheme.surfaceContainerHighest,
          foreground: scheme.onSurface,
        ),
      ConnectionStatus.disconnected ||
      ConnectionStatus.unreachable =>
        (background: scheme.errorContainer, foreground: scheme.onErrorContainer),
      // accent: connected state highlight
      ConnectionStatus.connected => (
          background: scheme.primaryContainer,
          foreground: scheme.onPrimaryContainer,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ConnectionController>();
    final status = controller.status;
    if (status == ConnectionStatus.connected) {
      return const SizedBox.shrink(key: bannerKey);
    }
    final theme = Theme.of(context);
    final colours = coloursFor(status, theme);
    final String message;
    switch (status) {
      case ConnectionStatus.connecting:
        message = 'Connecting to server...';
      case ConnectionStatus.disconnected:
        message = 'Disconnected — retrying';
      case ConnectionStatus.unreachable:
        final url = controller.unreachableUrl ?? 'the configured URL';
        message =
            'No Artalized server reachable at $url — start the server for this worktree first';
      case ConnectionStatus.connected:
        message = 'Connected';
    }
    return Container(
      key: bannerKey,
      width: double.infinity,
      color: colours.background,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Text(
        message,
        key: statusTextKey,
        textAlign: TextAlign.center,
        style: TextStyle(color: colours.foreground),
      ),
    );
  }
}
