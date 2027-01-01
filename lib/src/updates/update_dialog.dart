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

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/app_version_info.dart';
import '../endpoints/endpoint_list_controller.dart';
import '../theme/app_tokens.dart';
import '../widgets/section_header.dart';
import 'client_installer.dart';
import 'client_manifest_source.dart';
import 'client_update_status.dart';
import 'manual_upgrade_commands.dart';
import 'server_update_api_service.dart';
import 'server_update_status.dart';
import 'update_controller.dart';
import 'update_plan.dart';

/// Shows the running and newest client and server, and installs what the
/// install order allows. Opening it runs the check.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key});

  static const clientRunningKey = Key('update-client-running');
  static const clientNewestKey = Key('update-client-newest');
  static const clientNoteKey = Key('update-client-note');
  static const clientProgressKey = Key('update-client-progress');
  static const clientErrorKey = Key('update-client-error');
  static const installClientKey = Key('update-install-client');
  static const serverRunningKey = Key('update-server-running');
  static const serverNewestKey = Key('update-server-newest');
  static const serverNoteKey = Key('update-server-note');
  static const newestPairKey = Key('update-newest-pair');
  static const manualStepsKey = Key('update-manual-steps');
  static const lastUpgradeKey = Key('update-last-upgrade');
  static const upgradeProgressKey = Key('update-upgrade-progress');
  static const upgradeErrorKey = Key('update-upgrade-error');
  static const upgradeServerKey = Key('update-upgrade-server');
  static const confirmUpgradeKey = Key('update-confirm-upgrade');
  static const cancelUpgradeKey = Key('update-cancel-upgrade');
  static const checkAgainKey = Key('update-check-again');
  static const closeKey = Key('update-close');

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  static const double _width = 560;

  late final AppVersionInfo _versionInfo;
  late final UpdateController _controller;

  @override
  void initState() {
    super.initState();
    _versionInfo = context.read<AppVersionInfo>();
    final endpoints = context.read<EndpointListController>();
    _controller = UpdateController(
      versionInfo: _versionInfo,
      server: context.read<ServerUpdateApiService>(),
      manifestSource: context.read<ClientManifestSource>(),
      clientInstaller: context.read<ClientInstaller?>(),
      // The new version can serve another API major, which the run gate reads.
      onServerUpgradeEnded: () => unawaited(endpoints.probeAll()),
    );
    unawaited(_controller.check());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _upgradeServer({bool confirm = false}) async {
    final activeRuns = await _controller.upgradeServer(confirm: confirm);
    if (activeRuns.isEmpty || !mounted) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _ActiveRunsDialog(activeRuns: activeRuns),
    );
    if (confirmed == true && mounted) {
      await _upgradeServer(confirm: true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final plan = _controller.plan;
      final isBusy =
          _controller.isChecking ||
          _controller.isUpgrading ||
          _controller.isInstallingClient;
      return AlertDialog(
        title: const Text('Check for updates'),
        content: SizedBox(
          width: _width,
          child: plan == null
              ? const _Progress(label: 'Checking for updates')
              : SingleChildScrollView(child: _buildPlan(plan)),
        ),
        actions: [
          TextButton(
            key: UpdateDialog.checkAgainKey,
            onPressed: isBusy ? null : _controller.check,
            child: const Text('Check again'),
          ),
          TextButton(
            key: UpdateDialog.closeKey,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_controller.isInstallingClient ? 'Cancel' : 'Close'),
          ),
          if (_controller.canInstallClient)
            FilledButton(
              key: UpdateDialog.installClientKey,
              onPressed: isBusy ? null : _controller.installClient,
              child: Text(_installClientLabel(plan!)),
            ),
          if (plan?.offer == UpdateOffer.server)
            FilledButton(
              key: UpdateDialog.upgradeServerKey,
              onPressed: isBusy ? null : _upgradeServer,
              child: Text('Upgrade server to ${plan!.server.newestVersion}'),
            ),
        ],
      );
    },
  );

  Widget _buildPlan(UpdatePlan plan) {
    final server = plan.server;
    final clientNote = _clientNote(plan);
    final serverNote = _serverNote(plan);
    final failedClient = _controller.failedClientVersion;
    final clientError = _controller.clientInstallError;
    final upgrade = _controller.upgrade;
    final upgradeError = _controller.upgradeError;
    final lastUpgrade = server.lastUpgrade;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Client'),
        _VersionLine(
          key: UpdateDialog.clientRunningKey,
          label: 'Running',
          version: _runningClient,
        ),
        _VersionLine(
          key: UpdateDialog.clientNewestKey,
          label: 'Newest',
          version: plan.client.release?.build.toString(),
        ),
        if (clientNote != null)
          Text(clientNote, key: UpdateDialog.clientNoteKey),
        if (_controller.isInstallingClient)
          _Progress(
            key: UpdateDialog.clientProgressKey,
            label: 'Installing the client',
            share: _controller.clientDownload,
          ),
        if (clientError != null)
          Text(
            clientError,
            key: UpdateDialog.clientErrorKey,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          )
        else if (failedClient != null)
          Text(
            'Version $failedClient did not start, so this version was put '
            'back.',
            key: UpdateDialog.clientErrorKey,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: AppSpacing.lg),
        const SectionHeader(title: 'Server'),
        _VersionLine(
          key: UpdateDialog.serverRunningKey,
          label: 'Running',
          version: server.runningVersion,
        ),
        _VersionLine(
          key: UpdateDialog.serverNewestKey,
          label: 'Newest',
          version: server.newestVersion,
        ),
        if (serverNote != null)
          Text(serverNote, key: UpdateDialog.serverNoteKey),
        if (_controller.isUpgrading)
          _Progress(
            key: UpdateDialog.upgradeProgressKey,
            label: _progressLabel(plan, upgrade),
          ),
        if (upgradeError != null)
          Text(
            upgradeError,
            key: UpdateDialog.upgradeErrorKey,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (lastUpgrade != null && !_controller.isUpgrading)
          _LastUpgrade(key: UpdateDialog.lastUpgradeKey, result: lastUpgrade),
        if (_showsManualSteps(plan)) _buildManualSteps(server),
        const SizedBox(height: AppSpacing.lg),
        Text(_newestPair(plan), key: UpdateDialog.newestPairKey),
      ],
    );
  }

  /// Android's own installer decides when the new version starts.
  String _installClientLabel(UpdatePlan plan) {
    final build = plan.client.release!.build;
    if (kIsWeb) {
      return 'Reload to client $build';
    }
    final label = 'Install client $build';
    return defaultTargetPlatform == TargetPlatform.android
        ? label
        : '$label and restart';
  }

  String? get _runningClient {
    final version = _versionInfo.version;
    final buildNumber = _versionInfo.buildNumber ?? '';
    return version == null || buildNumber.isEmpty
        ? version
        : '$version+$buildNumber';
  }

  String? _clientNote(UpdatePlan plan) => switch (plan.client.state) {
    ClientCheckState.disabled =>
      'Looking for client updates is switched off in Settings.',
    ClientCheckState.unavailable =>
      'Update check unavailable: ${_problem(plan.client.problem)}',
    ClientCheckState.ok => switch (plan.clientHoldReason) {
      ClientHoldReason.noPackage =>
        'This release has no package that this client can install.',
      ClientHoldReason.outdatedHost =>
        'The page was reloaded, but its host still serves the old version. '
            'Ask whoever runs that host to update it to '
            '${plan.client.release!.build}.',
      ClientHoldReason.serverApiMajor =>
        'The newer client needs API major '
            '${plan.client.release!.publicApiMajor}, which this server does '
            'not serve. Upgrade the server first.',
      null when plan.offer == UpdateOffer.client =>
        'Install the newer client first. The server upgrade follows after it.',
      null => null,
    },
  };

  String _problem(ClientManifestProblem? problem) => switch (problem) {
    ClientManifestProblem.unreachable => 'artalized.com did not answer.',
    ClientManifestProblem.unsigned => 'the release list is not signed.',
    ClientManifestProblem.wrongSignature =>
      'the signature of the release list is wrong.',
    ClientManifestProblem.malformed => 'the release list cannot be read.',
    null => 'the version of this client is not known.',
  };

  String? _serverNote(UpdatePlan plan) {
    final server = plan.server;
    final newestMajor = server.newestPublicApiMajor;
    final reason = server.unavailableReason ?? server.cannotUpgradeMessage;
    return switch (server.state) {
      ServerCheckState.unavailable when server.isTooOld =>
        'Update check unavailable: this server is too old for it. Upgrade it '
            'by hand, in the way it was installed.',
      ServerCheckState.unavailable when reason == null =>
        'Update check unavailable.',
      ServerCheckState.unavailable => 'Update check unavailable: $reason',
      ServerCheckState.disabled =>
        'The update check is switched off on this server.',
      ServerCheckState.ok when !server.canUpgrade =>
        server.cannotUpgradeMessage,
      ServerCheckState.ok when newestMajor == null =>
        'The API major of the newest server is not known, so it cannot be '
            'installed from here.',
      ServerCheckState.ok when newestMajor != plan.clientPublicApiMajor =>
        'The newest server serves API major $newestMajor and this client '
            'needs ${plan.clientPublicApiMajor}, so it cannot be installed '
            'from here.',
      ServerCheckState.ok => null,
    };
  }

  String _progressLabel(UpdatePlan plan, ServerUpgradeProgress? upgrade) {
    final target = upgrade?.targetVersion ?? plan.server.newestVersion;
    final phase = upgrade?.phase;
    return phase == null
        ? 'Upgrading the server to $target'
        : 'Upgrading the server to $target ($phase)';
  }

  String _newestPair(UpdatePlan plan) {
    final reason = plan.server.newestPublicApiMajorReason;
    return switch (plan.newestPair) {
      PairCompatibility.compatible =>
        'Newest client and newest server: compatible',
      PairCompatibility.incompatible =>
        'Newest client and newest server: incompatible',
      PairCompatibility.unknown when reason != null =>
        'Newest client and newest server: unknown. $reason',
      PairCompatibility.unknown =>
        'Newest client and newest server: unknown',
    };
  }

  bool _showsManualSteps(UpdatePlan plan) =>
      !_controller.isUpgrading &&
      (plan.server.needsManualUpgrade ||
          plan.clientHoldReason == ClientHoldReason.serverApiMajor);

  Widget _buildManualSteps(ServerUpdateStatus server) => Column(
    key: UpdateDialog.manualStepsKey,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (server.isTooOld)
        for (final MapEntry(key: method, value: steps)
            in manualUpgradeCommands.entries) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(method),
          _Steps(steps: steps),
        ]
      else if (server.manualSteps.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.sm),
        const Text('To upgrade this server by hand, on its host:'),
        _Steps(steps: server.manualSteps),
      ],
    ],
  );
}

class _Progress extends StatelessWidget {
  const _Progress({super.key, required this.label, this.share});

  final String label;

  /// From 0 to 1; null when it is not known.
  final double? share;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label),
        const SizedBox(height: AppSpacing.sm),
        LinearProgressIndicator(value: share),
      ],
    ),
  );
}

class _VersionLine extends StatelessWidget {
  const _VersionLine({super.key, required this.label, required this.version});

  final String label;

  /// Null when it is not known.
  final String? version;

  @override
  Widget build(BuildContext context) => Text('$label: ${version ?? 'unknown'}');
}

/// Commands or instructions in order, each with its own copy button.
class _Steps extends StatelessWidget {
  const _Steps({required this.steps});

  final List<String> steps;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final step in steps)
        Row(
          children: [
            Expanded(child: SelectableText(step, style: AppTypeScale.code)),
            IconButton(
              tooltip: 'Copy',
              icon: const Icon(Icons.copy, size: AppIconSize.row),
              onPressed: () => Clipboard.setData(ClipboardData(text: step)),
            ),
          ],
        ),
    ],
  );
}

class _LastUpgrade extends StatelessWidget {
  const _LastUpgrade({super.key, required this.result});

  final ServerUpgradeResult result;

  String get _outcome {
    final target = result.targetVersion;
    final previous = result.previousVersion ?? 'the previous version';
    return switch (result.outcome) {
      ServerUpgradeOutcome.succeeded => 'The upgrade to $target succeeded.',
      ServerUpgradeOutcome.rolledBack =>
        'The upgrade to $target failed. The server went back to $previous.',
      ServerUpgradeOutcome.rollbackFailed =>
        'The upgrade to $target failed, and so did going back to $previous.',
      ServerUpgradeOutcome.notStarted =>
        'The upgrade to $target did not start. Nothing was installed.',
      ServerUpgradeOutcome.unknown =>
        'The upgrade to $target ended in a way this client does not know.',
    };
  }

  String get _finishedAt {
    final finishedAt = result.finishedAt?.toLocal().toString();
    return finishedAt == null ? '' : ' (${finishedAt.substring(0, 16)})';
  }

  @override
  Widget build(BuildContext context) {
    final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);
    final error = result.error;
    final rollbackError = result.rollbackError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.sm),
        Text('Last upgrade$_finishedAt: $_outcome'),
        if (error != null) Text(error, style: errorStyle),
        if (rollbackError != null) Text(rollbackError, style: errorStyle),
        if (result.outcome == ServerUpgradeOutcome.rollbackFailed)
          _Steps(steps: result.manualSteps),
      ],
    );
  }
}

/// Asks the owner to accept that the upgrade interrupts [activeRuns].
class _ActiveRunsDialog extends StatelessWidget {
  const _ActiveRunsDialog({required this.activeRuns});

  final List<ActiveRun> activeRuns;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Interrupt active runs?'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('The upgrade restarts the server and interrupts:'),
          const SizedBox(height: AppSpacing.sm),
          for (final run in activeRuns)
            Text(
              run.workspacePath.isEmpty
                  ? run.name
                  : '${run.name} (${run.workspacePath})',
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        key: UpdateDialog.cancelUpgradeKey,
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: UpdateDialog.confirmUpgradeKey,
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Upgrade anyway'),
      ),
    ],
  );
}

Future<void> showUpdateDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const UpdateDialog(),
);
