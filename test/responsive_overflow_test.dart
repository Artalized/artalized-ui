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

// REQ-UI-087 AC-001 (second half): a no-overflow widget sweep over every
// route-level surface, at the three widths `AppBreakpoints` names (360 =
// compact, 768 = medium, 1440 = expanded). This is deliberately a widget
// test, not an integration test per screen per width -- see this file's own
// Rationale in tasks/task-06.md: every *behavioural* compact criterion is
// covered by the integration suite instead (req_ui_087_test.dart).
//
// Each surface is built with the fake API services under
// `integration_test/helpers/` and populated with real (occasionally
// deliberately long) content, never the empty state -- an empty-state screen
// overflows nothing and would make the sweep vacuously green.
//
// REQ-UI-132 adds the widths on both sides of each breakpoint and the 320 px
// window minimum. Surfaces render with the app theme and the bundled IBM Plex
// fonts: the default test font draws every glyph as a full square, which
// reports overflows the application does not have.

import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';
import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_incidents_api_service.dart';
import '../integration_test/helpers/fake_pipeline_api_service.dart';
import '../integration_test/helpers/fake_pipeline_launcher_api_service.dart';
import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';
import '../integration_test/helpers/fake_project_api_service.dart';
import '../integration_test/helpers/fake_running_pipelines_api_service.dart';

const _project = Project(
  id: 'proj-overflow-sweep',
  name: 'Overflow Sweep Project With A Deliberately Long Display Name',
  workspacePath: '/tmp/overflow-sweep-project/a/deliberately/long/workspace/path',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-overflow-alpha',
  pipelineConfig:
      '.artalized/pipelines/overflow-alpha-a-deliberately-long-config-file-name.yaml',
  status: 'registered',
);

const _pipelineBeta = Pipeline(
  id: 'pipe-overflow-beta',
  pipelineConfig: '.artalized/pipelines/overflow-beta.yaml',
  status: 'registered',
);

const _runningRun = PipelineRun(
  id: 'run-overflow-active',
  runNumber: 42,
  branch: 'feature/a-deliberately-long-branch-name-for-overflow-sweeping',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

const _terminalRun = PipelineRun(
  id: 'run-overflow-recent',
  runNumber: 41,
  branch: 'main',
  status: 'completed',
  startedAt: '2026-01-01T00:00:00Z',
  endedAt: '2026-01-01T00:05:00Z',
);

Incident _openIncident(int id) => Incident(
      id: id,
      runId: _runningRun.id,
      pipelineId: _pipelineAlpha.id,
      nodeId: 'deploy',
      nodeType: 'script',
      failureReason:
          'A deliberately long failure reason, long enough to exercise wrap '
          'and ellipsis handling in the incidents row layout at every width.',
      severity: 'error',
      resolved: false,
      occurrenceCount: 3,
      createdAt: '2026-01-01T00:00:00Z',
      lastOccurredAt: '2026-01-01T00:05:00Z',
    );

const List<double> _widths = [
  320, 360, 598, 599, 600, 601, 768, 800, 1022, 1023, 1024, 1025, 1440,
];

/// Forces the test surface to a logical [width] at 800 logical px tall.
/// `devicePixelRatio` must be pinned alongside `physicalSize` -- without it
/// the logical width is the physical size divided by the host's real DPR
/// and the case silently exercises the wrong width class (see
/// `ui/integration_test/pipeline_overview_test.dart:370`).
Future<void> _loadBundledFonts() async {
  final loader = FontLoader('IBM Plex Sans');
  for (final weight in ['Regular', 'SemiBold']) {
    final bytes = File('assets/fonts/IBMPlexSans-$weight.ttf').readAsBytes();
    loader.addFont(bytes.then((value) => ByteData.view(value.buffer)));
  }
  await loader.load();
}

void _setWidth(WidgetTester tester, double width) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
}

void _expectNoOverflow(WidgetTester tester, String reason) {
  expect(tester.takeException(), isNull, reason: reason);
  expect(find.byType(ErrorWidget), findsNothing, reason: reason);
}

/// A monitor fake with a real (two-node) DAG and one run, so the cockpit's
/// DAG pane, run header and inspector all render actual content instead of
/// an empty/error state -- built on the status-bar-only
/// `FakePipelineMonitorApiService` (whose `getDag`/`listRuns` are
/// unimplemented stand-ins) rather than duplicating its unrelated surface.
class _MonitorFake extends FakePipelineMonitorApiService {
  @override
  Future<List<PipelineRun>> listRuns() async => const [_runningRun];

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot.fromJson({
        'run_id': runId,
        'nodes': const [
          {
            'id': 'research',
            'type': 'agent',
            'name': 'Research a deliberately long node label',
            'run_state': 'completed',
          },
          {
            'id': 'deploy',
            'type': 'script',
            'name': 'Deploy',
            'run_state': 'failed',
          },
        ],
        'edges': const [
          {'source': 'research', 'target': 'deploy'},
        ],
      });
}

Widget _monitorHarness() {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
    ],
    child: MaterialApp(theme: buildDarkAppTheme(), 
      home: PipelineMonitorScreen(
        project: _project,
        pipeline: _pipelineAlpha,
        monitorService: _MonitorFake(),
      ),
    ),
  );
}

Widget _loginHarness() {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
      ChangeNotifierProvider<AppVersionInfo>(create: (_) => AppVersionInfo()),
      ChangeNotifierProvider<ServerConfig>(
        create: (_) => ServerConfig(initialUrl: 'http://localhost:8765'),
      ),
      Provider<QrScanner>.value(value: const UnsupportedQrScanner()),
    ],
    child: MaterialApp(theme: buildDarkAppTheme(), home: LoginScreen()),
  );
}

/// REQ-UI-120: the no-project workbench replaces the pre-workbench project
/// picker. [projects] empty is its empty state; [listFails] is its error
/// state; [serverReachable] false is its disconnected state.
Widget _noProjectHarness({
  List<Project> projects = const [],
  bool listFails = false,
  bool serverReachable = true,
}) {
  final auth = AuthController(FakeAuthClient());
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ConnectionController>(
        create: (_) => ConnectionController(
          serverConfig: ServerConfig(initialUrl: 'http://localhost:8765'),
          authController: auth,
          requestTimeout: const Duration(milliseconds: 200),
          httpClient: http_testing.MockClient(
            (_) async => serverReachable
                ? http.Response('{"status":"ok"}', 200)
                : http.Response('unavailable', 503),
          ),
        ),
      ),
      ChangeNotifierProvider<ProjectListController>(
        create: (_) => ProjectListController(
          FakeProjectApiService(
            initialProjects: projects,
            shouldFail: listFails,
          ),
        )..loadProjects(),
      ),
    ],
    child: MaterialApp(theme: buildDarkAppTheme(), 
      home: WorkbenchNoProjectShell(onProjectAvailable: (_) {}),
    ),
  );
}

Widget _noProjectEmptyHarness() => _noProjectHarness();
Widget _noProjectErrorHarness() => _noProjectHarness(listFails: true);
Widget _noProjectDisconnectedHarness() =>
    _noProjectHarness(listFails: true, serverReachable: false);

Widget _pipelineOverviewHarness() {
  final controller = PipelineOverviewController(
    projectId: _project.id,
    api: FakePipelineOverviewApiService(
      initialPipelines: const [_pipelineAlpha, _pipelineBeta],
      initialRunning: [
        RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _runningRun),
      ],
      initialTerminal: [
        RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _terminalRun),
      ],
    ),
  )..initialize();
  // REQ-UI-091 AC 3 moved the Incidents entry point off this screen and into
  // the shell's bottom panel, so the overview no longer takes an incidents
  // controller. `_incidentsHarness` below still covers the incidents layout.
  // REQ-UI-062: the editor-launch gate resolves available, so the header
  // row is measured with its "Open in editor" overflow menu present.
  return MaterialApp(theme: buildDarkAppTheme(), 
    home: Provider<EditorLaunchServiceFactory>.value(
      value: () => FakeEditorLaunchService(available: true),
      child: ChangeNotifierProvider<PipelineOverviewController>.value(
        value: controller,
        child: ProjectOverviewTab(project: _project),
      ),
    ),
  );
}

Widget _incidentsHarness() {
  final controller = IncidentsController(
    api: FakeIncidentsApiService(
      initialIncidents: [_openIncident(1), _openIncident(2)],
    ),
    pipelineApi: FakePipelineApiService(),
    projectId: _project.id,
  )..initialize();
  return MaterialApp(theme: buildDarkAppTheme(), 
    home: IncidentsScreen(project: _project, controller: controller),
  );
}

Widget _packsHarness() {
  final controller = PacksController(
    FakePacksApiServiceForOverflow(),
    projectId: _project.id,
    workspacePath: _project.workspacePath,
  )..load();
  return MaterialApp(theme: buildDarkAppTheme(), 
    home: PacksScreen(project: _project, controller: controller),
  );
}

Widget _settingsHarness() {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>(
        create: (_) => AuthController(FakeAuthClient()),
      ),
      ChangeNotifierProvider<AppVersionInfo>(create: (_) => AppVersionInfo()),
      ChangeNotifierProvider<ServerConfig>(
        create: (_) => ServerConfig(initialUrl: 'http://localhost:8765'),
      ),
      ChangeNotifierProvider<ThemeModeController>(
        create: (_) => ThemeModeController(),
      ),
    ],
    child: MaterialApp(theme: buildDarkAppTheme(), home: SettingsScreen()),
  );
}

Widget _launcherHarness() {
  return MaterialApp(theme: buildDarkAppTheme(), 
    home: PipelineLauncherScreen(
      project: _project,
      pipeline: _pipelineAlpha,
      launcherService: FakePipelineLauncherApiService(
        scan: const [
          InputDescriptor(
            inputId: 'topic',
            label: 'A deliberately long input label to exercise row layout',
            type: InputType.text,
            isRequired: true,
          ),
          InputDescriptor(
            inputId: 'confirm',
            label: 'Confirm',
            type: InputType.boolean,
          ),
        ],
        branches: const ['main', 'feature/overflow-sweep'],
      ),
    ),
  );
}

/// REQ-UI-092 added a Test cases row to the sidebar's Pipelines section, whose
/// count this service feeds. Deliberately long case names keep the sweep
/// honest -- an empty list would render no row at all and make the sidebar's
/// narrow-width case vacuously green.
class _TestRunnerFake implements TestRunnerApiService {
  @override
  Future<List<TestCaseSummary>> listTestCases(String pipelineId) async => const [
        TestCaseSummary(
          filename: 'happy_path.yaml',
          name: 'A deliberately long happy-path test case name',
          description: 'Exercises the full pipeline with nominal inputs.',
        ),
        TestCaseSummary(
          filename: 'review_gate.yaml',
          name: 'Review gate',
          description: 'Stops at the review gate and resumes on approval.',
        ),
      ];

  @override
  Future<TestCase> readTestCase(String pipelineId, String caseName) =>
      throw UnimplementedError('the sweep only lists cases, never reads one');
}

Widget _shellHarness() {
  final auth = AuthController(FakeAuthClient());
  final serverConfig = ServerConfig(initialUrl: 'http://localhost:8765');
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ServerConfig>.value(value: serverConfig),
      ChangeNotifierProvider<ConnectionController>(
        create: (_) => ConnectionController(
          serverConfig: serverConfig,
          authController: auth,
          requestTimeout: const Duration(milliseconds: 200),
        ),
      ),
      ChangeNotifierProvider<ProjectListController>(
        create: (_) => ProjectListController(
          FakeProjectApiService(initialProjects: const [_project]),
        )..loadProjects(),
      ),
      Provider<RunningPipelinesApiServiceFactory>.value(
        value: () => FakeRunningPipelinesApiService(
          pipelinesByProject: {
            _project.id: [_pipelineAlpha, _pipelineBeta],
          },
          runsByPipeline: {
            _pipelineAlpha.id: [_runningRun],
          },
        ),
      ),
      Provider<TestRunnerApiService>.value(value: _TestRunnerFake()),
      Provider<IncidentsApiServiceFactory>.value(
        value: () => FakeIncidentsApiService(initialIncidents: [_openIncident(1)]),
      ),
      Provider<PipelineApiService>.value(value: FakePipelineApiService()),
      Provider<EditorLaunchServiceFactory>.value(
        value: () => FakeEditorLaunchService(available: false),
      ),
      Provider<PipelineOverviewApiServiceFactory>.value(
        value: () => FakePipelineOverviewApiService(
          initialPipelines: const [_pipelineAlpha, _pipelineBeta],
          initialRunning: [
            RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _runningRun),
          ],
          initialTerminal: [
            RunningRunSummary(pipelineId: _pipelineAlpha.id, run: _terminalRun),
          ],
        ),
      ),
      Provider<MonitorServiceFactory>.value(
        value: (projectId, pipelineId) => _MonitorFake(),
      ),
      Provider<LaunchedRunsRegistry>.value(value: LaunchedRunsRegistry()),
    ],
    child: MaterialApp(theme: buildDarkAppTheme(), home: WorkbenchShell(project: _project)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadBundledFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-087 AC-001, REQ-UI-132: no overflow at any swept width', () {
    final surfaces = <String, Widget Function()>{
      'LoginScreen': _loginHarness,
      'no-project workbench, empty (WorkbenchNoProjectShell)':
          _noProjectEmptyHarness,
      'no-project workbench, error (WorkbenchNoProjectShell)':
          _noProjectErrorHarness,
      'no-project workbench, disconnected (WorkbenchNoProjectShell)':
          _noProjectDisconnectedHarness,
      'the shell itself (WorkbenchShell)': _shellHarness,
      'pipelines list (ProjectOverviewTab)': _pipelineOverviewHarness,
      'run monitor (PipelineMonitorScreen)': _monitorHarness,
      'incidents (IncidentsScreen)': _incidentsHarness,
      'packs (PacksScreen)': _packsHarness,
      'settings (SettingsScreen)': _settingsHarness,
      'launcher (PipelineLauncherScreen)': _launcherHarness,
    };

    for (final entry in surfaces.entries) {
      testWidgets(
        '${entry.key} does not overflow at any swept width',
        (tester) async {
          addTearDown(tester.view.reset);
          for (final width in _widths) {
            _setWidth(tester, width);
            await tester.pumpWidget(entry.value());
            await tester.pumpAndSettle();
            _expectNoOverflow(tester, '${entry.key} at ${width}px');
          }
        },
      );
    }
  });

  group('REQ-UI-132: resizing a mounted shell across the breakpoints', () {
    testWidgets('no step from 1100 px down to 320 px and back overflows', (
      tester,
    ) async {
      const narrowing = <double>[1100, 1025, 1023, 800, 601, 599, 320];

      addTearDown(tester.view.reset);
      _setWidth(tester, narrowing.first);
      await tester.pumpWidget(_shellHarness());
      await tester.pumpAndSettle();

      for (final width in [...narrowing, ...narrowing.reversed]) {
        _setWidth(tester, width);
        await tester.pumpAndSettle();
        _expectNoOverflow(tester, 'resized to ${width}px');
      }
    });
  });

  group('REQ-UI-080: settings fits a short viewport', () {
    // The shell gives Settings far less than 800 px of height; the
    // 'Pair a device' row once pushed Licences and Sign out off the bottom.
    testWidgets('scrolls instead of overflowing at 1440x400', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(1440, 400);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_settingsHarness());
      await tester.pumpAndSettle();
      _expectNoOverflow(tester, 'settings at 1440x400');

      await tester.scrollUntilVisible(
        find.byKey(SettingsScreen.logoutButtonKey),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(SettingsScreen.logoutButtonKey).hitTestable(),
          findsOneWidget);
    });
  });

  group('REQ-UI-087 AC-002/AC-004: compact destinations at 360 px', () {
    testWidgets(
      'Runs, Launch, Incidents and Threads all render without overflow',
      (tester) async {
        addTearDown(tester.view.reset);
        _setWidth(tester, 360);
        await tester.pumpWidget(_shellHarness());
        await tester.pumpAndSettle();
        _expectNoOverflow(tester, 'compact Runs destination (default)');

        for (final name in ['launch', 'incidents', 'threads', 'runs']) {
          await tester.tap(find.byKey(CompactShell.destinationKey(name)));
          await tester.pumpAndSettle();
          _expectNoOverflow(tester, 'compact "$name" destination');
        }
      },
    );
  });

  group('REQ-UI-087 AC-001: no screen hard-codes its own width breakpoint', () {
    // The one module allowed to define the 600/1024 thresholds -- widening
    // this list is a visible diff a reviewer must approve, not a silent
    // one-line edit inside the matcher below.
    const exemptFile = 'lib/src/theme/app_breakpoints.dart';

    // A "bare comparison" -- an inequality operator immediately beside the
    // literal -- deliberately narrower than "contains 600 or 1024" so this
    // does not false-positive on unrelated numeric literals elsewhere in
    // `lib/src/screens` and `lib/src/shell` (e.g. pixel sizes, durations).
    final bareComparison = RegExp(
      r'[<>]=?\s*(600|1024)(\.0)?\b|\b(600|1024)(\.0)?\s*[<>]=?',
    );

    test('no bare 600/1024 width comparison outside app_breakpoints.dart', () {
      final offenders = <String>[];
      for (final dirPath in ['lib/src/screens', 'lib/src/shell']) {
        final dir = Directory(dirPath);
        expect(
          dir.existsSync(),
          isTrue,
          reason: '$dirPath must exist for this scan to mean anything',
        );
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final relativePath = entity.path.replaceAll(r'\', '/');
          if (relativePath.endsWith(exemptFile)) continue;
          for (final line in entity.readAsLinesSync()) {
            if (bareComparison.hasMatch(line)) {
              offenders.add('$relativePath: ${line.trim()}');
            }
          }
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'every width threshold must come from AppBreakpoints, not a '
            'screen-local literal:\n${offenders.join('\n')}',
      );
    });
  });
}

/// A minimal [PacksApiService] fake local to this file: the shared
/// `FakePacksApiService` under `integration_test/helpers/` seeds via
/// constructor args this sweep does not otherwise need, so a small local
/// double with a deliberately long pack name is enough to exercise the
/// tile's row layout without pulling in install/remove plumbing.
class FakePacksApiServiceForOverflow implements PacksApiService {
  @override
  Future<List<PackSummary>> listInstalledPacks(String workspacePath) async => [
        const PackSummary(
          name: 'artalized/a-deliberately-long-pack-name-for-overflow-sweeping',
          version: '1.2.3',
          vendored: true,
          pipelinesShipped: 4,
          pipelinesRegistered: 4,
        ),
      ];

  @override
  Future<List<PackSummary>> listAvailablePacks() async => const [];

  @override
  Future<PackInstallResult> installBundledPack(
    String projectId,
    String packName,
  ) async => throw UnimplementedError();

  @override
  Future<PackInstallResult> installArtifactPack(
    String projectId, {
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  }) async => throw UnimplementedError();

  @override
  Future<PackInstallResult> installGitPack(
    String projectId, {
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  }) async => throw UnimplementedError();

  @override
  Future<List<PipelineReadiness>> getReadiness(String projectId) async =>
      const [];

  @override
  Future<void> removePack(String projectId, String packName) async {}

  @override
  Future<ClaudeLoginGrants> getClaudeLoginGrants() async =>
      const ClaudeLoginGrants();

  @override
  Future<void> allowClaudeLogin(String? packName) async {}

  @override
  Future<void> withdrawClaudeLogin(String? packName) async {}

  @override
  Future<void> allowPermission(String packName, String capability) async {}

  @override
  Future<void> withdrawPermission(String packName, String capability) async {}
}
