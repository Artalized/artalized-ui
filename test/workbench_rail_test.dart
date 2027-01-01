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
import 'dart:io';

import 'package:artalized_ui/src/auth/auth_controller.dart';
import 'package:artalized_ui/src/connection/connection_controller.dart';
import 'package:artalized_ui/src/connection/connection_status.dart';
import 'package:artalized_ui/src/endpoints/endpoint_chip.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_controller.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_store.dart';
import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:artalized_ui/src/endpoints/server_endpoint.dart';
import 'package:artalized_ui/src/incidents/incidents_api_service.dart';
import 'package:artalized_ui/src/incidents/incidents_controller.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/incident.dart';
import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/models/project.dart';
import 'package:artalized_ui/src/projects/project_list_controller.dart';
import 'package:artalized_ui/src/pipelines/pipeline_api_service.dart';
import 'package:artalized_ui/src/pipelines/pipeline_overview_api_service.dart'
    show NodeRunStateChange, RunStateChange;
import 'package:artalized_ui/src/running/project_attention_controller.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_controller.dart';
import 'package:artalized_ui/src/shell/workbench_activity_controller.dart';
import 'package:artalized_ui/src/shell/workbench_destination.dart';
import 'package:artalized_ui/src/shell/project_menu.dart';
import 'package:artalized_ui/src/shell/workbench_project_actions.dart';
import 'package:artalized_ui/src/shell/workbench_rail.dart';
import 'package:artalized_ui/src/shell/workbench_shell.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:artalized_ui/src/theme/app_theme.dart';
import 'package:artalized_ui/src/theme/app_tokens.dart';
import 'package:artalized_ui/src/widgets/keyboard_focus_ring_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_auth_client.dart';

const _currentProject = Project(
  id: 'proj-1',
  name: 'Current project',
  workspacePath: '/tmp/current',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);
const _otherProject = Project(
  id: 'proj-2',
  name: 'Other project',
  workspacePath: '/tmp/other',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

class _FakeProjectList extends ChangeNotifier implements ProjectListController {
  _FakeProjectList(this._projects);

  final List<Project> _projects;

  @override
  List<Project> get projects => _projects;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Incident _openIncident(int id) => Incident(
  id: id,
  runId: 'run-$id',
  pipelineId: 'pipeline-1',
  failureReason: 'boom $id',
  severity: 'error',
  resolved: false,
  occurrenceCount: 1,
  createdAt: '2026-04-27T00:00:00Z',
  lastOccurredAt: '2026-04-27T00:00:00Z',
);

const _railOrder = [
  'Projects',
  'Overview',
  'Runs',
  'Incidents',
  'Packs',
  'Threads',
  'Settings',
];

const _railKeys = [
  WorkbenchRail.projectsKey,
  WorkbenchRail.overviewKey,
  WorkbenchRail.runsKey,
  WorkbenchRail.incidentsKey,
  WorkbenchRail.packsKey,
  WorkbenchRail.threadsKey,
  WorkbenchRail.settingsKey,
];

const _expandedWidths = [1440.0, 1024.0];
const _allWidths = [..._expandedWidths, 800.0];
const _endpointName = 'Laptop (local)';

Rect _railRect(WidgetTester tester) =>
    tester.getRect(find.byType(WorkbenchRail));

void _expectInsideRail(WidgetTester tester, Finder finder, String what) {
  final rail = _railRect(tester);
  final rect = tester.getRect(finder);
  expect(rect.left, greaterThanOrEqualTo(rail.left), reason: what);
  expect(rect.right, lessThanOrEqualTo(rail.right), reason: what);
}

/// Each destination label is one untruncated line, no larger than caption.
void _expectLabelsFit(WidgetTester tester) {
  for (final label in _railOrder) {
    final finder = find.descendant(
      of: find.byType(WorkbenchRail),
      matching: find.text(label),
    );
    final paragraph = tester.renderObject<RenderParagraph>(finder);
    expect(paragraph.maxLines, 1, reason: label);
    expect(paragraph.softWrap, isFalse, reason: label);
    expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    expect(
      paragraph.getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width + 0.01),
      reason: '$label is truncated',
    );
    expect(
      paragraph.text.style!.fontSize,
      lessThanOrEqualTo(AppTypeScale.caption.fontSize!),
      reason: label,
    );
    _expectInsideRail(tester, finder, label);
  }
}

/// The labels of the rail entries drawn selected (none when no destination is
/// shown, i.e. a run or editor tab is).
List<String> _selectedLabels(WidgetTester tester) {
  final index = tester
      .widget<NavigationRail>(find.byType(NavigationRail))
      .selectedIndex;
  return index == null ? const <String>[] : [_railOrder[index]];
}

void main() {
  group('WorkbenchRail', () {
    late IncidentsController incidents;
    late RunningPipelinesController runningPipelines;
    late _FakeThreadUnreadSource threadUnread;
    late WorkbenchActivityController activity;
    late WorkbenchPageController pageController;

    // "Incidents" has about 1 px to spare in the strip, so label fit is only
    // meaningful with the bundled font, not the test default font.
    setUpAll(() async {
      final bytes = File(
        'assets/fonts/IBMPlexSans-Regular.ttf',
      ).readAsBytesSync();
      await (FontLoader(
        AppTypeScale.caption.fontFamily!,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    });

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    Future<void> pumpRail(
      WidgetTester tester, {
      required int incidentCount,
      required int threadCount,
      double width = 1440,
      double textScale = 1,
      bool otherProjectNeedsAttention = false,
    }) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final endpoints = EndpointListController(
        store: InMemoryEndpointListStore(),
        probe: EndpointProbe(),
      );
      await endpoints.bootstrap(
        migrationSeedUrl: 'http://localhost:8765',
        seedEndpoints: const [
          ServerEndpoint(
            id: 'ep-a',
            url: 'http://localhost:8765',
            name: _endpointName,
            colorValue: 0xFF1565C0,
          ),
        ],
      );
      runningPipelines = RunningPipelinesController(
        api: _FakeRunningPipelinesApi(),
      );
      incidents = IncidentsController(
        api: _FakeIncidentsApi(
          open: List.generate(incidentCount, _openIncident),
        ),
        pipelineApi: _FakePipelineApi(),
        projectId: 'proj-1',
      );
      await incidents.initialize();
      threadUnread = _FakeThreadUnreadSource()..setCount(threadCount);
      activity = WorkbenchActivityController(
        runningPipelines: runningPipelines,
        incidents: incidents,
        threadUnread: threadUnread,
      );
      pageController = WorkbenchPageController(
        projectId: 'proj-1',
        preferences: WorkbenchPreferences(),
      );

      final projectList = _FakeProjectList(const [
        _currentProject,
        _otherProject,
      ]);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthController>.value(
              value: AuthController(FakeAuthClient()),
            ),
            Provider<WorkbenchProjectActions>.value(
              value: WorkbenchProjectActions(
                projectList: projectList,
                currentProjectId: () => _currentProject.id,
                switchProject: (_) async {},
              ),
            ),
            ChangeNotifierProvider<WorkbenchPageController>.value(
              value: pageController,
            ),
            ChangeNotifierProvider<WorkbenchActivityController>.value(
              value: activity,
            ),
            Provider<Project>.value(value: _currentProject),
            ChangeNotifierProvider<ProjectListController>.value(
              value: projectList,
            ),
            Provider<WorkbenchProjectSwitcher>.value(value: (_) async {}),
            ChangeNotifierProvider<EndpointListController>.value(
              value: endpoints,
            ),
            ChangeNotifierProvider<ConnectionController>.value(
              value: _FakeConnection(),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: KeyboardFocusRingOverlay(child: child!),
            ),
            home: ProjectAttentionScope(
              controller: _FakeAttention(otherProjectNeedsAttention),
              child: const Scaffold(
                body: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [WorkbenchRail()],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    tearDown(() {
      activity.dispose();
      incidents.dispose();
      runningPipelines.dispose();
      pageController.dispose();
    });

    testWidgets('renders all seven destinations', (tester) async {
      await pumpRail(tester, incidentCount: 0, threadCount: 0);

      expect(find.byKey(WorkbenchRail.projectsKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.overviewKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.runsKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.incidentsKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.packsKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.threadsKey), findsOneWidget);
      expect(find.byKey(WorkbenchRail.settingsKey), findsOneWidget);
    });

    // REQ-UI-128 AC-001 (retargets REQ-UI-099 AC-009's persistent
    // destination tabs): a destination replaces the main view and adds no tab.
    testWidgets('destinations select a page; the rail marks '
        'the shown one', (tester) async {
      await pumpRail(tester, incidentCount: 0, threadCount: 0);

      await tester.tap(find.byKey(WorkbenchRail.runsKey));
      await tester.pump();
      expect(pageController.activePage, isNull);
      expect(pageController.activeDestination, WorkbenchDestination.runs);
      expect(_selectedLabels(tester), ['Runs']);

      await tester.tap(find.byKey(WorkbenchRail.overviewKey));
      await tester.pump();

      expect(pageController.activeDestination, WorkbenchDestination.overview);
      expect(_selectedLabels(tester), ['Overview']);
    });

    testWidgets('showing a run clears the rail selection and a destination '
        'replaces the run', (tester) async {
      await pumpRail(tester, incidentCount: 0, threadCount: 0);
      const tab = WorkbenchPage(
        id: 'runMonitor:run-1',
        kind: WorkbenchPageKind.runMonitor,
        title: 'recipe-check',
        runId: 'run-1',
      );

      pageController.open(tab);
      await tester.pump();
      expect(_selectedLabels(tester), isEmpty);

      await tester.tap(find.byKey(WorkbenchRail.settingsKey));
      await tester.pump();
      expect(_selectedLabels(tester), ['Settings']);
      expect(pageController.activePage, isNull);
    });

    testWidgets('Projects selects the Projects page and opens no menu '
        '(REQ-UI-135)', (tester) async {
      await pumpRail(tester, incidentCount: 0, threadCount: 0);

      await tester.tap(find.byKey(WorkbenchRail.projectsKey));
      await tester.pumpAndSettle();

      expect(pageController.activeDestination, WorkbenchDestination.projects);
      expect(_selectedLabels(tester), ['Projects']);
      expect(find.byType(PopupMenuItem<ProjectMenuAction>), findsNothing);
    });

    testWidgets('incidents and threads badges are absent at zero count', (
      tester,
    ) async {
      await pumpRail(tester, incidentCount: 0, threadCount: 0);

      final incidentsBadge = tester.widget<Badge>(
        find.byKey(WorkbenchRail.incidentsBadgeKey),
      );
      final threadsBadge = tester.widget<Badge>(
        find.byKey(WorkbenchRail.threadsBadgeKey),
      );
      expect(incidentsBadge.isLabelVisible, isFalse);
      expect(threadsBadge.isLabelVisible, isFalse);
    });

    testWidgets('incidents and threads badges are present at count 3', (
      tester,
    ) async {
      await pumpRail(tester, incidentCount: 3, threadCount: 3);

      final incidentsBadge = tester.widget<Badge>(
        find.byKey(WorkbenchRail.incidentsBadgeKey),
      );
      final threadsBadge = tester.widget<Badge>(
        find.byKey(WorkbenchRail.threadsBadgeKey),
      );
      expect(incidentsBadge.isLabelVisible, isTrue);
      expect(threadsBadge.isLabelVisible, isTrue);
    });

    group('REQ-UI-130: slim labelled rail', () {
      for (final width in _allWidths) {
        testWidgets('is the 64 px token width at ${width.toInt()} px', (
          tester,
        ) async {
          await pumpRail(
            tester,
            incidentCount: 3,
            threadCount: 3,
            width: width,
          );

          expect(AppSpacing.railWidth, 64);
          expect(_railRect(tester).width, AppSpacing.railWidth);
          expect(
            tester.widget<NavigationRail>(find.byType(NavigationRail)).minWidth,
            AppSpacing.railWidth,
          );
        });

        testWidgets('shows the swatch endpoint chip at ${width.toInt()} px', (
          tester,
        ) async {
          await pumpRail(
            tester,
            incidentCount: 0,
            threadCount: 0,
            width: width,
          );

          final chip = find.byKey(EndpointChip.chipKey);
          expect(
            find.descendant(of: chip, matching: find.byType(CircleAvatar)),
            findsOneWidget,
          );
          expect(find.text(_endpointName), findsNothing);
          _expectInsideRail(tester, chip, 'endpoint chip');
          expect(
            find.byTooltip('Server: $_endpointName, Connected'),
            findsOneWidget,
          );
        });

        testWidgets('keeps badges and the attention dot inside the strip at '
            '${width.toInt()} px', (tester) async {
          await pumpRail(
            tester,
            incidentCount: 150,
            threadCount: 1500,
            width: width,
            otherProjectNeedsAttention: true,
          );

          for (final key in [
            WorkbenchRail.incidentsBadgeKey,
            WorkbenchRail.threadsBadgeKey,
          ]) {
            final label = find.descendant(
              of: find.byKey(key),
              matching: find.byType(Text),
            );
            expect(label, findsOneWidget);
            _expectInsideRail(tester, label, '$key');
          }
          expect(find.text('99+'), findsNWidgets(2));
          _expectInsideRail(
            tester,
            find.byKey(WorkbenchRail.projectsAttentionKey),
            'attention dot',
          );
        });

        testWidgets('gives every destination a semantics label and a 40 px '
            'tap target at ${width.toInt()} px', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpRail(
            tester,
            incidentCount: 3,
            threadCount: 3,
            width: width,
          );

          for (var index = 0; index < _railKeys.length; index++) {
            final target = find
                .ancestor(
                  of: find.byKey(_railKeys[index]),
                  matching: find.byWidgetPredicate((w) => w is InkResponse),
                )
                .first;
            final size = tester.getSize(target);
            expect(size.width, greaterThanOrEqualTo(40));
            expect(size.height, greaterThanOrEqualTo(40));
            _expectInsideRail(tester, target, _railOrder[index]);
            expect(
              find.bySemanticsLabel(RegExp(_railOrder[index])),
              findsWidgets,
            );
          }
          semantics.dispose();
        });

        testWidgets('keeps the selection and the keyboard focus ring inside '
            'the strip at ${width.toInt()} px', (tester) async {
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.alwaysTraditional;
          addTearDown(
            () => FocusManager.instance.highlightStrategy =
                FocusHighlightStrategy.automatic,
          );
          await pumpRail(
            tester,
            incidentCount: 3,
            threadCount: 3,
            width: width,
          );

          await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
          await tester.pumpAndSettle();
          expect(_selectedLabels(tester), ['Incidents']);
          _expectInsideRail(
            tester,
            find.byType(NavigationIndicator).at(3),
            'selection indicator',
          );

          final ringed = <String>{};
          for (var press = 0; press < 12; press++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            final paint = tester.widget<CustomPaint>(
              find.byKey(KeyboardFocusRingOverlay.ringKey),
            );
            final ring = (paint.painter! as FocusRingPainter).rect;
            expect(ring.left, greaterThanOrEqualTo(_railRect(tester).left));
            expect(ring.right, lessThanOrEqualTo(_railRect(tester).right));
            for (var index = 0; index < _railKeys.length; index++) {
              if (ring.contains(
                tester.getCenter(find.byKey(_railKeys[index])),
              )) {
                ringed.add(_railOrder[index]);
              }
            }
          }
          expect(ringed, _railOrder.toSet());
        });
      }

      for (final width in _expandedWidths) {
        testWidgets('fits every label on one line at ${width.toInt()} px', (
          tester,
        ) async {
          await pumpRail(
            tester,
            incidentCount: 3,
            threadCount: 3,
            width: width,
          );

          _expectLabelsFit(tester);
        });
      }

      testWidgets('grows with the text scaler so labels still fit', (
        tester,
      ) async {
        await pumpRail(tester, incidentCount: 3, threadCount: 3, textScale: 2);

        expect(_railRect(tester).width, AppSpacing.railWidth * 2);
        _expectLabelsFit(tester);
      });

      testWidgets('never shrinks below the token under a small text scale', (
        tester,
      ) async {
        await pumpRail(
          tester,
          incidentCount: 0,
          threadCount: 0,
          textScale: 0.8,
        );

        expect(_railRect(tester).width, AppSpacing.railWidth);
      });

      testWidgets('stays icon-only with tooltips at 800 px', (tester) async {
        await pumpRail(tester, incidentCount: 0, threadCount: 0, width: 800);

        expect(
          tester.widget<NavigationRail>(find.byType(NavigationRail)).labelType,
          NavigationRailLabelType.none,
        );
        for (var index = 0; index < _railKeys.length; index++) {
          expect(
            find.descendant(
              of: find.byKey(_railKeys[index]),
              matching: find.byTooltip(_railOrder[index]),
            ),
            findsOneWidget,
          );
        }
      });
    });
  });
}

class _FakeConnection extends ChangeNotifier implements ConnectionController {
  @override
  ConnectionStatus get status => ConnectionStatus.connected;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAttention extends ChangeNotifier
    implements ProjectAttentionController {
  _FakeAttention(this.otherProjectsNeedAttention);

  @override
  final bool otherProjectsNeedAttention;

  @override
  ProjectAttention attentionFor(String projectId) => ProjectAttention.none;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRunningPipelinesApi implements RunningPipelinesApiService {
  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController = StreamController<NodeRunStateChange>.broadcast();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> subscribeProject(String projectId) async {}

  @override
  Future<void> unsubscribeProject(String projectId) async {}

  @override
  Future<List<Pipeline>> listPipelines(String projectId) async => const [];

  @override
  Future<List<PipelineRun>> listRunsForPipeline(
    String projectId,
    String pipelineId,
  ) async => const [];

  @override
  Future<List<ProjectRun>> listRunsForProject(
    String projectId, {
    required List<String> statuses,
  }) async => throw ProjectRunListingUnsupported();

  @override
  Future<DagSnapshot> getDag(String runId, String projectId) async =>
      throw UnimplementedError('not exercised by this test');

  @override
  Future<void> subscribeRun(String runId) async {}

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    if (!_runStateController.isClosed) _runStateController.close();
    if (!_nodeStateController.isClosed) _nodeStateController.close();
  }
}

class _FakeIncidentsApi implements IncidentsApiService {
  _FakeIncidentsApi({required this.open});

  final List<Incident> open;
  final _createdController = StreamController<Incident>.broadcast();

  @override
  Future<void> initialize() async {}

  @override
  Future<List<Incident>> listIncidents({
    bool? resolved,
    String? pipelineId,
    String? projectId,
  }) async => List.of(open);

  @override
  Future<List<int>> resolveIncidents(
    List<int> incidentIds, {
    required String projectId,
  }) => throw UnimplementedError();

  @override
  Stream<List<int>> get incidentsClosed => const Stream.empty();

  @override
  Stream<Incident> get incidentCreated => _createdController.stream;

  @override
  void dispose() {
    if (!_createdController.isClosed) _createdController.close();
  }
}

class _FakePipelineApi implements PipelineApiService {
  @override
  Future<List<Pipeline>> listPipelines(String projectId) async => const [];
}

class _FakeThreadUnreadSource extends ChangeNotifier
    implements WorkbenchThreadUnreadSource {
  int _unreadThreadCount = 0;

  @override
  int get unreadThreadCount => _unreadThreadCount;

  void setCount(int value) {
    _unreadThreadCount = value;
  }

  @override
  List<WorkbenchRunThread> get threads => const [];

  @override
  bool get isLoaded => true;

  @override
  Future<void> refresh() async {}

  @override
  void markThreadRead(String runId, String threadKey) {}

  @override
  void trackRuns(Iterable<WorkbenchTrackedRun> runs) {}
}
