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

import '../auth/auth_controller.dart';
import '../theme/app_tokens.dart';

/// Persistent top-level notice for two `AuthController` facts that no single
/// screen owns: the server's no-auth mode, and a secure-storage failure.
///
/// Wired above the `Navigator` in `ArtalizedApp` (via `MaterialApp.builder`)
/// rather than into any one screen's `AppBar`, so it stays visible across the
/// whole authenticated experience -- the workbench and every screen pushed
/// on top of it -- without threading it through each screen individually.
///
/// The two conditions are independent and can both apply at once (e.g. a
/// no-auth session whose bootstrap-time secure-storage read also failed), so
/// each renders as its own row rather than one collapsing the other.
class SessionStatusBanner extends StatelessWidget {
  const SessionStatusBanner({super.key});

  static const noAuthBadgeKey = Key('no-auth-mode-badge');
  static const persistenceErrorBannerKey = Key('persistence-error-banner');

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();
    final showNoAuthBadge = auth.bootstrapped && auth.isAnonymousSession;
    final persistenceError = auth.bootstrapped ? auth.persistenceError : null;

    if (!showNoAuthBadge && persistenceError == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showNoAuthBadge)
          Container(
            key: noAuthBadgeKey,
            width: double.infinity,
            color: theme.colorScheme.tertiaryContainer,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.lock_open,
                  size: 16,
                  color: theme.colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'No-auth mode — connected without signing in',
                  style: TextStyle(
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                ),
              ],
            ),
          ),
        if (persistenceError != null)
          Container(
            key: persistenceErrorBannerKey,
            width: double.infinity,
            color: theme.colorScheme.errorContainer,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: Text(
              'Could not save your session securely: $persistenceError. '
              "You'll need to reconnect next time the app starts.",
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
      ],
    );
  }
}
