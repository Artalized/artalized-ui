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

// REQ-BUG-026: the Threads destination lists the threads the rail's Threads
// badge counts -- one row per thread of the project's live runs, unread ones
// marked and first -- and each row opens its run's monitor at the thread's
// conversation. One group per acceptance criterion, driven through the
// rendered rail and rows of the workbench composition.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-026',
  name: 'REQ-BUG-026 Project',
  workspacePath: '/tmp/test-req-bug-026',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

Pipeline _pipeline(String name) => Pipeline(
  id: 'id-$name',
  pipelineConfig: '.artalized/pipelines/$name.yaml',
  status: 'registered',
);

PipelineRun _run(String id, int number) => PipelineRun(
  id: id,
  runNumber: number,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:0$number:00Z',
);

const _nodes = [
  DagNode(
    id: 'build',
    label: 'Build',
    kind: DagNodeKind.script,
    state: DagNodeState.completed,
  ),
  DagNode(
    id: 'gate',
    label: 'Release gate',
    kind: DagNodeKind.hitl,
    state: DagNodeState.completed,
  ),
];

// The server always lists a run's notes thread, posted to or not.
const _emptyNotes = ChatThread(
  threadKey: 'global',
  kind: 'global',
  label: 'Run Notes',
  unreadCount: 0,
);

const _readNotes = ChatThread(
  threadKey: 'global',
  kind: 'global',
  label: 'Run Notes',
  lastMessagePreview: 'Looks fine to me.',
  lastActivityAt: '2026-01-01T03:00:00Z',
  unreadCount: 0,
);

// The server labels a node thread with its latest prompt, not the node name.
ChatThread _gateThread({required int unread, required String at}) => ChatThread(
  threadKey: 'nr-gate',
  kind: 'node',
  nodeId: 'gate',
  nodeRunId: 'nr-gate',
  label: 'Ship it to production?',
  lastMessagePreview: 'Ship it to production?',
  lastActivityAt: at,
  unreadCount: unread,
);

class _MonitorService extends FakePipelineMonitorApiService {
  _MonitorService({required super.runs, super.initialThreads})
    : super(dagNodes: _nodes);

  final _pending = StreamController<HitlPendingItem>.broadcast();

  void emitPending(HitlPendingItem item) => _pending.add(item);

  @override
  Stream<HitlPendingItem> get hitlPending => _pending.stream;

  @override
  void dispose() {}
}

/// Signs in to a workbench whose project has one live run per entry of
/// [threadsByPipeline], numbered from 1 in order. Returns the monitor services
/// by pipeline name.
Future<Map<String, _MonitorService>> _pumpWorkbench(
  WidgetTester tester,
  Map<String, List<ChatThread>> threadsByPipeline, {
  Size size = const Size(1440, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(const <String, Object>{});
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  addTearDown(server.stop);

  final names = threadsByPipeline.keys.toList();
  final pipelines = [for (final name in names) _pipeline(name)];
  final runs = {
    for (final (index, name) in names.indexed)
      name: _run('run-$name', index + 1),
  };
  final services = {
    for (final name in names)
      name: _MonitorService(
        runs: [runs[name]!],
        initialThreads: threadsByPipeline[name],
      ),
  };

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: [_project]),
      pipelineApiService: FakePipelineApiService(initialPipelines: pipelines),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: pipelines,
        initialRunning: [
          for (final name in names)
            RunningRunSummary(pipelineId: 'id-$name', run: runs[name]!),
        ],
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: {_project.id: pipelines},
        runsByPipeline: {
          for (final name in names) 'id-$name': [runs[name]!],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      monitorServiceFactory: (_, pipelineId) => services.values.elementAt(
        pipelines.indexWhere((pipeline) => pipeline.id == pipelineId),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
  return services;
}

Finder get _rows => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith('workbench-threads-document-row-');
});

Finder get _unreadMarkers => find.descendant(
  of: find.byKey(ThreadsDocument.listKey),
  matching: find.byType(ThreadUnreadBadge),
);

int _railBadgeCount(WidgetTester tester) {
  final badge = tester.widget<Badge>(find.byKey(WorkbenchRail.threadsBadgeKey));
  return badge.isLabelVisible ? int.parse((badge.label! as Text).data!) : 0;
}

void _expectInRow(Key rowKey, String text) => expect(
  find.descendant(of: find.byKey(rowKey), matching: find.textContaining(text)),
  findsWidgets,
  reason: '$rowKey names "$text"',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final mixedThreads = {
    'deploy': [
      _readNotes,
      _gateThread(unread: 2, at: '2026-01-01T01:00:00Z'),
    ],
    'nightly': [
      _emptyNotes,
      _gateThread(unread: 0, at: '2026-01-01T04:00:00Z'),
    ],
    'quiet': [_emptyNotes],
  };
  final deployGate = ThreadsDocument.rowKey('run-deploy', 'nr-gate');
  final deployNotes = ThreadsDocument.rowKey('run-deploy', 'global');
  final nightlyGate = ThreadsDocument.rowKey('run-nightly', 'nr-gate');

  testWidgets('AC-001: one row per thread names its pipeline, run number and '
      'node or run, with its last activity; a run with no thread has none', (
    tester,
  ) async {
    await _pumpWorkbench(tester, mixedThreads);
    await openRailDestination(tester, WorkbenchRail.threadsKey);

    expect(_rows, findsNWidgets(3));
    _expectInRow(deployGate, 'Release gate');
    _expectInRow(deployGate, 'deploy');
    _expectInRow(deployGate, '#1');
    _expectInRow(deployNotes, 'Run notes');
    _expectInRow(deployNotes, 'deploy');
    _expectInRow(deployNotes, '#1');
    _expectInRow(nightlyGate, 'nightly');
    _expectInRow(nightlyGate, '#2');
    for (final (row, iso) in [
      (deployGate, '2026-01-01T01:00:00Z'),
      (deployNotes, '2026-01-01T03:00:00Z'),
      (nightlyGate, '2026-01-01T04:00:00Z'),
    ]) {
      final stamp = tester.widget<RelativeTimestamp>(
        find.descendant(
          of: find.byKey(row),
          matching: find.byType(RelativeTimestamp),
        ),
      );
      expect(stamp.iso, iso);
    }
    expect(
      find.descendant(
        of: find.byKey(ThreadsDocument.listKey),
        matching: find.textContaining('quiet'),
      ),
      findsNothing,
    );
    expect(find.textContaining('Threads are viewed per run'), findsNothing);
  });

  testWidgets('AC-001: a thread a live run starts while the tab is open gets '
      'its row and its unread marker', (tester) async {
    final services = await _pumpWorkbench(tester, {
      'deploy': [_emptyNotes],
    });
    await openRailDestination(tester, WorkbenchRail.threadsKey);
    expect(_rows, findsNothing);

    final service = services['deploy']!;
    service.threadsToReturn = [
      _emptyNotes,
      _gateThread(unread: 1, at: '2026-01-01T05:00:00Z'),
    ];
    service.emitPending(
      const HitlPendingItem(
        runId: 'run-deploy',
        nodeId: 'gate',
        nodeRunId: 'nr-gate',
        nodeLabel: 'Ship it to production?',
        timestamp: '2026-01-01T05:00:00Z',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(deployGate), findsOneWidget);
    expect(_unreadMarkers, findsOneWidget);
    expect(_railBadgeCount(tester), 1);
  });

  testWidgets('AC-002: unread threads are marked and sort above read ones, and '
      'the marked rows number what the rail badge counts', (tester) async {
    await _pumpWorkbench(tester, mixedThreads);
    await openRailDestination(tester, WorkbenchRail.threadsKey);

    // deploy's gate thread is the oldest, but the only unread one.
    final order = [
      deployGate,
      nightlyGate,
      deployNotes,
    ].map((key) => tester.getTopLeft(find.byKey(key)).dy).toList();
    expect(order, orderedEquals([...order]..sort()));
    expect(
      find.descendant(of: find.byKey(deployGate), matching: _unreadMarkers),
      findsOneWidget,
    );
    expect(_unreadMarkers, findsNWidgets(_railBadgeCount(tester)));
    expect(_railBadgeCount(tester), 1);
  });

  group('AC-003 a row opens the thread', () {
    testWidgets('a node thread selects its node on the inspector Thread tab '
        'and is read from then on', (tester) async {
      await _pumpWorkbench(tester, mixedThreads);
      await openRailDestination(tester, WorkbenchRail.threadsKey);

      await tester.tap(find.byKey(deployGate));
      await tester.pumpAndSettle();

      expect(find.byType(PipelineMonitorScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(MonitorInspector.tabViewKey('Thread')),
          matching: find.byWidgetPredicate(
            (widget) => widget is NodeThreadView && widget.nodeId == 'gate',
          ),
        ),
        findsOneWidget,
      );
      expect(_railBadgeCount(tester), 0);

      // The server keeps counting a node thread's turns, so coming back must
      // not mark the same turns unread again.
      await openRailDestination(tester, WorkbenchRail.threadsKey);
      expect(find.byKey(deployGate), findsOneWidget);
      expect(_unreadMarkers, findsNothing);
      expect(_railBadgeCount(tester), 0);
    });

    testWidgets('an open monitor switched to another run goes back to the '
        'thread\'s run', (tester) async {
      final services = await _pumpWorkbench(tester, mixedThreads);
      final earlier = _run('run-deploy-earlier', 9);
      services['deploy']!.runs.add(earlier);
      await openRunFromRunsPage(tester, 'run-deploy');
      await tester.tap(find.byKey(PipelineMonitorScreen.runSelectorKey));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('#9').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('#9'), findsOneWidget);

      await openRailDestination(tester, WorkbenchRail.threadsKey);
      await tester.tap(find.byKey(deployGate));
      await tester.pumpAndSettle();

      final thread = tester.widget<NodeThreadView>(find.byType(NodeThreadView));
      expect((thread.runId, thread.nodeId), ('run-deploy', 'gate'));
    });

    testWidgets('a run-level thread opens the run notes over its run', (
      tester,
    ) async {
      await _pumpWorkbench(tester, mixedThreads);
      await openRailDestination(tester, WorkbenchRail.threadsKey);

      await tester.tap(find.byKey(deployNotes));
      await tester.pumpAndSettle();

      final notes = tester.widget<GlobalChatScreen>(
        find.byType(GlobalChatScreen),
      );
      expect(notes.runId, 'run-deploy');
      expect(
        find.byType(PipelineMonitorScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('the compact shell lists the same rows and opens them', (
      tester,
    ) async {
      await _pumpWorkbench(tester, mixedThreads, size: const Size(480, 900));
      await openCompactDestination(tester, 'threads');
      expect(_rows, findsNWidgets(3));

      await tester.tap(find.byKey(deployGate));
      await pumpUntil(
        tester,
        () => find.byType(NodeThreadView).evaluate().isNotEmpty,
        description: 'the gate thread on the phone inspector',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<NodeThreadView>(find.byType(NodeThreadView)).nodeId,
        'gate',
      );
    });
  });

  testWidgets('AC-004: with no thread the tab says so and lists no run', (
    tester,
  ) async {
    await _pumpWorkbench(tester, {
      'deploy': [_emptyNotes],
    });
    await openRailDestination(tester, WorkbenchRail.threadsKey);

    expect(find.byKey(ThreadsDocument.emptyKey), findsOneWidget);
    expect(find.text('No threads yet'), findsOneWidget);
    expect(_rows, findsNothing);
    expect(
      find.descendant(
        of: find.byKey(ThreadsDocument.emptyKey),
        matching: find.byType(WorkbenchRunRow),
      ),
      findsNothing,
    );
  });

  testWidgets('AC-005: the demo reaches an unread node thread from the Threads '
      'tab', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(const <String, Object>{});
    await tester.pumpWidget(buildDemoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await waitForWorkbench(tester);
    await openRailDestination(tester, WorkbenchRail.threadsKey);

    final gateRow = find.ancestor(
      of: find.descendant(
        of: find.byKey(ThreadsDocument.listKey),
        matching: find.text('Reviewer gate'),
      ),
      matching: _rows,
    );
    await pumpUntil(
      tester,
      () => gateRow.evaluate().isNotEmpty,
      description: 'the demo gate thread row',
    );
    expect(
      find.descendant(of: gateRow, matching: find.byType(ThreadUnreadBadge)),
      findsOneWidget,
    );

    await tester.tap(gateRow);
    await pumpUntil(
      tester,
      () => find.byType(NodeThreadView).evaluate().isNotEmpty,
      description: 'the demo gate conversation',
    );
    expect(
      find.descendant(
        of: find.byKey(MonitorInspector.tabViewKey('Thread')),
        matching: find.byType(NodeThreadView),
      ),
      findsOneWidget,
    );
  });
}
