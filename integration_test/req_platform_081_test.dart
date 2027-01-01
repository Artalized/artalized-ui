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

// REQ-PLATFORM-081 AC-002, AC-005, AC-006, AC-008: Check for updates, driven
// from Settings through the rendered dialog against a real WebSocket server.
// The client half comes from a fake manifest source: no test may contact
// artalized.com.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';

typedef _Json = Map<String, dynamic>;

const _restart = 'artalized server restart';

class _FakeManifestSource extends ClientManifestSource {
  _FakeManifestSource(this._build, this._major);

  final String _build;
  final int _major;

  @override
  Future<ClientRelease> fetch() async => ClientRelease(
    version: _build.split('+').first,
    build: ClientBuild.tryParse(_build)!,
    publicApiMajor: _major,
    assets: [
      ClientReleaseAsset(
        platform: 'linux',
        name: 'client.tar.gz',
        url: Uri.parse('https://artalized.com/client.tar.gz'),
        sha256: 'a' * 64,
        size: 1,
      ),
    ],
  );
}

class _FakeInstaller implements ClientInstaller {
  final Completer<void> gate = Completer<void>();
  final List<String> installed = [];

  @override
  String? get failedVersion => '0.1.5+5';

  @override
  Future<bool> canDeliver(ClientReleaseAsset asset) async => true;

  @override
  Future<void> install(
    ClientReleaseAsset asset, {
    void Function(double share)? onProgress,
    bool Function()? isCancelled,
  }) async {
    installed.add(asset.name);
    onProgress?.call(0.5);
    await gate.future;
    throw const ClientInstallException('The checksum is wrong.');
  }
}

_Json _checkReply([_Json changes = const {}]) => {
  'type': 'update.check_ok',
  'check': 'ok',
  'running_version': '0.2.0',
  'running_public_api_major': kClientPublicApiMajor,
  'newest_version': '0.3.0',
  'newest_public_api_major': kClientPublicApiMajor,
  'install_method': 'uv-tool',
  'can_upgrade': true,
  'manual_steps': ['uv tool install --upgrade artalized', _restart],
  ...changes,
};

/// Answers the update calls from [check] and [upgrade], and records them.
class _UpdateServer {
  _UpdateServer(this._mock);

  final MockServer _mock;
  _Json check = _checkReply();
  _Json Function(_Json request) upgrade = (_) => throw StateError('no upgrade');
  final List<_Json> upgradeRequests = [];

  String get url => _mock.url;

  static Future<_UpdateServer> start({int apiMajor = kClientPublicApiMajor}) async {
    final mock = await MockServer.start();
    addTearDown(mock.stop);
    final server = _UpdateServer(mock);
    final discovery =
        jsonDecode(
              File(
                'integration_test/fixtures/discovery_document_wire.json',
              ).readAsStringSync(),
            )
            as _Json;
    discovery['public_api_major'] = apiMajor;
    discovery['server_version'] = '0.1.0';
    mock.respondTo(
      '/health',
      (_) => const MockResponse(body: '{"status":"ok"}'),
    );
    mock.respondTo('/api', (_) => MockResponse(body: jsonEncode(discovery)));
    mock.respondToWebSocket('/', server._serve);
    return server;
  }

  Future<void> _serve(MockWebSocketSession session) async {
    try {
      await session.receiveJson();
      session.sendJson({'type': 'auth_ok', 'user_id': 'owner'});
      while (true) {
        final request = await session.receiveJson();
        if (request['type'] == 'update.check') {
          session.sendJson(check);
        } else if (request['type'] == 'server.upgrade') {
          upgradeRequests.add(request);
          session.sendJson(upgrade(request));
        }
      }
    } on StateError {
      // The client closed the connection.
    }
  }
}

Future<void> _openDialog(
  WidgetTester tester,
  _UpdateServer server, {
  String newestClient = '0.1.0+3',
  int newestClientMajor = kClientPublicApiMajor,
  ClientInstaller? installer,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      clientManifestSource: _FakeManifestSource(
        newestClient,
        newestClientMajor,
      ),
      clientInstaller: installer,
      appVersionInfo: AppVersionInfo(
        packageInfo: PackageInfo(
          appName: 'Artalized',
          packageName: 'com.artalized.artalizedUi',
          version: '0.1.0',
          buildNumber: '3',
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(WorkbenchNoProjectShell.settingsKey));
  await tester.pumpAndSettle();
  final action = find.byKey(SettingsScreen.checkForUpdatesKey);
  expect(action, findsOneWidget);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pump();
  await _waitFor(tester, UpdateDialog.newestPairKey);
}

Future<void> _waitFor(WidgetTester tester, Key key) async {
  try {
    await pumpUntil(tester, () => find.byKey(key).evaluate().isNotEmpty);
  } on TimeoutException {
    // The expectation below reports it.
  }
  expect(find.byKey(key), findsOneWidget);
}

/// All text under [key], one line per text widget.
String _text(WidgetTester tester, Key key) {
  final scope = find.byKey(key);
  expect(scope, findsOneWidget);
  final texts = find.descendant(
    of: scope,
    matching: find.byWidgetPredicate((w) => w is Text || w is SelectableText),
    matchRoot: true,
  );
  return tester
      .widgetList(texts)
      .map(
        (widget) => widget is Text
            ? widget.data ?? ''
            : (widget as SelectableText).data ?? '',
      )
      .join('\n');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows both halves and whether the newest pair is compatible', (
    tester,
  ) async {
    final server = await _UpdateServer.start();
    for (final (major, reason, expected) in [
      (kClientPublicApiMajor, null, 'compatible'),
      (kClientPublicApiMajor + 1, null, 'incompatible'),
      (null, 'The platform manifest does not list 0.3.0.', 'unknown'),
    ]) {
      server.check = _checkReply({
        'newest_public_api_major': major,
        'newest_public_api_major_reason': reason,
      });
      await _openDialog(tester, server);

      expect(_text(tester, UpdateDialog.clientRunningKey), contains('0.1.0+3'));
      expect(_text(tester, UpdateDialog.clientNewestKey), contains('0.1.0+3'));
      expect(_text(tester, UpdateDialog.serverRunningKey), contains('0.2.0'));
      expect(_text(tester, UpdateDialog.serverNewestKey), contains('0.3.0'));
      final pair = _text(tester, UpdateDialog.newestPairKey).toLowerCase();
      expect(pair, contains(': $expected'));
      expect(pair, contains(reason?.toLowerCase() ?? ''));
      expect(
        find.byKey(UpdateDialog.upgradeServerKey),
        major == kClientPublicApiMajor ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('a newer client comes before the server upgrade', (tester) async {
    final server = await _UpdateServer.start();
    await _openDialog(tester, server, newestClient: '0.2.0+7');

    expect(_text(tester, UpdateDialog.clientNewestKey), contains('0.2.0+7'));
    expect(_text(tester, UpdateDialog.clientNoteKey), contains('first'));
    expect(find.byKey(UpdateDialog.upgradeServerKey), findsNothing);
  });

  testWidgets('the newer client is installed from the dialog, and a failure is '
      'shown', (tester) async {
    final server = await _UpdateServer.start();
    final installer = _FakeInstaller();
    await _openDialog(
      tester,
      server,
      newestClient: '0.2.0+7',
      installer: installer,
    );
    expect(
      _text(tester, UpdateDialog.clientErrorKey),
      contains('0.1.5+5 did not start'),
    );

    await tester.tap(find.byKey(UpdateDialog.installClientKey));
    await _waitFor(tester, UpdateDialog.clientProgressKey);
    expect(installer.installed, ['client.tar.gz']);
    expect(find.byKey(UpdateDialog.upgradeServerKey), findsNothing);

    installer.gate.complete();
    await pumpUntil(
      tester,
      () => find.byKey(UpdateDialog.clientProgressKey).evaluate().isEmpty,
    );
    expect(
      _text(tester, UpdateDialog.clientErrorKey),
      contains('The checksum is wrong.'),
    );
  });

  testWidgets('a client that would lose the server is held back, with the '
      'steps for the server', (tester) async {
    final server = await _UpdateServer.start();
    server.check = _checkReply({
      'can_upgrade': false,
      'cannot_upgrade_reason': 'not_registered',
      'newest_public_api_major': kClientPublicApiMajor + 1,
    });
    await _openDialog(
      tester,
      server,
      newestClient: '1.0.0+9',
      newestClientMajor: kClientPublicApiMajor + 1,
    );

    expect(
      _text(tester, UpdateDialog.clientNoteKey),
      contains('API major ${kClientPublicApiMajor + 1}'),
    );
    expect(_text(tester, UpdateDialog.manualStepsKey), contains(_restart));
  });

  testWidgets('an upgrade names the active runs, waits, and shows its result', (
    tester,
  ) async {
    final server = await _UpdateServer.start();
    server.upgrade = (request) => request['confirm'] == true
        ? {
            'type': 'server.upgrade_started',
            'attempt_id': 'a-1',
            'target_version': '0.3.0',
          }
        : {
            'type': 'server.upgrade_warning',
            'running_pipelines': [
              {
                'pipeline_id': 'p-1',
                'name': 'nightly-build',
                'workspace_path': '/work/shop',
              },
            ],
          };
    await _openDialog(tester, server);

    await tester.tap(find.byKey(UpdateDialog.upgradeServerKey));
    await _waitFor(tester, UpdateDialog.confirmUpgradeKey);
    await tester.pumpAndSettle();
    expect(find.textContaining('nightly-build'), findsOneWidget);
    expect(find.textContaining('/work/shop'), findsOneWidget);

    // Cancelling starts nothing.
    await tester.tap(find.byKey(UpdateDialog.cancelUpgradeKey));
    await tester.pumpAndSettle();
    expect(server.upgradeRequests.map((r) => r['confirm']), [false]);

    await tester.tap(find.byKey(UpdateDialog.upgradeServerKey));
    await _waitFor(tester, UpdateDialog.confirmUpgradeKey);
    await tester.pumpAndSettle();
    server.check = _checkReply({
      'running_version': '0.3.0',
      'can_upgrade': false,
      'cannot_upgrade_reason': 'no_newer_version',
      'last_upgrade': {
        'attempt_id': 'a-1',
        'previous_version': '0.2.0',
        'target_version': '0.3.0',
        'outcome': 'succeeded',
        'manual_steps': <String>[],
        'finished_at': '2026-12-24T08:00:00+00:00',
      },
    });
    await tester.tap(find.byKey(UpdateDialog.confirmUpgradeKey));
    await _waitFor(tester, UpdateDialog.upgradeProgressKey);
    expect(
      _text(tester, UpdateDialog.upgradeProgressKey),
      contains('0.3.0'),
    );
    await pumpUntil(
      tester,
      () => find.byKey(UpdateDialog.lastUpgradeKey).evaluate().isNotEmpty,
      timeout: const Duration(seconds: 15),
      description: 'the upgrade result',
    );

    expect(server.upgradeRequests.last, {
      'type': 'server.upgrade',
      'target_version': '0.3.0',
      'client_public_api_major': kClientPublicApiMajor,
      'confirm': true,
    });
    expect(_text(tester, UpdateDialog.lastUpgradeKey), contains('succeeded'));
    expect(_text(tester, UpdateDialog.serverRunningKey), contains('0.3.0'));
    expect(find.byKey(UpdateDialog.upgradeServerKey), findsNothing);
    expect(find.byKey(UpdateDialog.manualStepsKey), findsNothing);
  });

  testWidgets('a failed upgrade and rollback show both errors', (tester) async {
    final server = await _UpdateServer.start();
    server.check = _checkReply({
      'last_upgrade': {
        'attempt_id': 'a-1',
        'previous_version': '0.2.0',
        'target_version': '0.3.0',
        'outcome': 'rollback_failed',
        'error': 'Version 0.3.0 did not answer.',
        'rollback_error': 'The install of 0.2.0 failed.',
        'manual_steps': ['pipx install --force artalized', _restart],
        'finished_at': '2026-12-24T08:00:00+00:00',
      },
    });
    await _openDialog(tester, server);

    final result = _text(tester, UpdateDialog.lastUpgradeKey);
    expect(result, contains('Version 0.3.0 did not answer.'));
    expect(result, contains('The install of 0.2.0 failed.'));
    expect(result, contains('pipx install --force artalized'));
  });

  testWidgets('shows copyable steps instead of an install where the server '
      'cannot be upgraded', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final server = await _UpdateServer.start();
    for (final (reason, message, step) in [
      (
        'not_registered',
        'This server does not run as a registered service.',
        'uv tool install --upgrade artalized',
      ),
      (
        'checkout_install',
        'This server runs from a checkout.',
        'Update the checkout at /src/artalized',
      ),
      (
        'not_owner',
        'Only the owner can upgrade this server.',
        'uv tool install --upgrade artalized',
      ),
    ]) {
      server.check = _checkReply({
        'can_upgrade': false,
        'cannot_upgrade_reason': reason,
        'cannot_upgrade_message': message,
        'manual_steps': [step, _restart],
      });
      await _openDialog(tester, server);

      expect(find.byKey(UpdateDialog.upgradeServerKey), findsNothing);
      expect(_text(tester, UpdateDialog.serverNoteKey), contains(message));
      final steps = _text(tester, UpdateDialog.manualStepsKey);
      expect(steps.indexOf(step), greaterThanOrEqualTo(0));
      expect(steps.indexOf(_restart), greaterThan(steps.indexOf(step)));

      copied = null;
      final copy = find.descendant(
        of: find.byKey(UpdateDialog.manualStepsKey),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(copy.first);
      await tester.tap(copy.first);
      await tester.pump();
      expect(copied, step);
    }
  });

  testWidgets('a server without the call shows the commands of every install '
      'method', (tester) async {
    final server = await _UpdateServer.start();
    server.check = {
      'type': 'error',
      'message': "Unknown message type: 'update.check'",
    };
    await _openDialog(tester, server);

    expect(
      _text(tester, UpdateDialog.serverNoteKey),
      contains('Update check unavailable'),
    );
    expect(_text(tester, UpdateDialog.serverRunningKey), contains('0.1.0'));
    expect(find.byKey(UpdateDialog.upgradeServerKey), findsNothing);
    final steps = _text(tester, UpdateDialog.manualStepsKey);
    for (final part in [
      'uv tool or install.sh',
      'uv tool install --upgrade artalized',
      'pipx',
      'pipx install --force artalized',
      'Checkout',
    ]) {
      expect(steps, contains(part));
    }
    expect(_restart.allMatches(steps), hasLength(3));
  });

  testWidgets('a server of the previous API major can be checked and upgraded, '
      'and stays closed for run actions', (tester) async {
    const previous = kClientPublicApiMajor - 1;
    final server = await _UpdateServer.start(apiMajor: previous);
    server.check = _checkReply({'running_public_api_major': previous});
    server.upgrade = (_) => {
      'type': 'error',
      'code': 'upgrade_not_started',
      'message': 'The upgrade did not start; nothing was installed.',
    };
    await _openDialog(tester, server);
    final endpoints = Provider.of<EndpointListController>(
      tester.element(find.byType(UpdateDialog)),
      listen: false,
    );
    await endpoints.probeAll();

    await tester.tap(find.byKey(UpdateDialog.upgradeServerKey));
    await _waitFor(tester, UpdateDialog.upgradeErrorKey);
    expect(server.upgradeRequests, hasLength(1));
    expect(
      _text(tester, UpdateDialog.upgradeErrorKey),
      contains('nothing was installed'),
    );
    expect(endpoints.activeAllowsRunActions, isFalse);
  });
}
