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

// REQ-UI-134: a failed run handed to the platform's failed-run helper from the
// run monitor, through the real WebSocket services against a MockServer whose
// frames were captured from a live server (fixtures/run_fix_helper_wire.json).
// The gate's output and the run's result are JSON text inside JSON text there,
// as on the wire.
//
// Needs no live server, so it never skips.

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/monitor_navigation.dart';
import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';
import 'helpers/token_wire_fixtures.dart';

typedef _Json = Map<String, dynamic>;

const _project = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

/// The same project as somebody who does not own the server sees it.
const _sharedProject = Project(
  id: 'proj-1',
  name: 'Test Project',
  workspacePath: '/tmp/test-project',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
  canModify: false,
);

const _failedNode = 'deploy';

const _missingLogin =
    "assistant login missing: AI step 'review' has no Claude login to use, so "
    'no step was started; remedy: Let the pack use the host login with '
    '`artalized pack grant --capability oauth_session --pack acme/tools`, with '
    '`claude` signed in on the host';

/// The server side of one test. [flow] picks the helper's answer: `diff`,
/// `inputs`, `grant` or `explain`.
class _Wire {
  _Wire({
    this.flow = 'diff',
    this.offersHelper = true,
    this.knowsVerb = true,
    this.failedNodes = 1,
    this.runStatus = 'failed',
    this.dropFirstWatch = false,
    this.group,
    this.failureReason,
  });

  final _Json fixture = loadTokenWireFixture('run_fix_helper_wire.json');
  final String flow;
  final bool offersHelper;
  final bool knowsVerb;
  final int failedNodes;
  final String runStatus;
  final bool dropFirstWatch;

  /// The node group the failed node is in, or null for none.
  final String? group;

  /// Replaces the captured failure reason of the failed run.
  final String? failureReason;

  final List<_Json> received = [];
  final List<MockWebSocketSession> _helperSubscribers = [];
  int _gateTurn = 0;
  bool _approved = false;
  bool _cancelled = false;
  bool _continued = false;
  int _watches = 0;

  _Json get _flow => fixture[flow] as _Json;
  _Json get _diff => fixture['diff'] as _Json;

  Pipeline pipeline(String name) => Pipeline.fromJson(fixture[name] as _Json);

  PipelineRun get failedRun => PipelineRun.fromJson(
    (_reply(fixture['failed_run'], 'runs_list')['runs'] as List).single
        as _Json,
  );

  String get helperRunId => _reply(_flow, 'runs_fix_ok')['helper_run_id'];
  String get continuationRunId =>
      (fixture['runs_continue_ok'] as _Json)['continuation_run_id'] as String;

  List<_Json> sent(String type) => [
    for (final frame in received)
      if (frame['type'] == type) frame,
  ];

  static _Json _reply(Object? group, String name) =>
      (group! as _Json)[name] as _Json;

  Future<void> serve(MockWebSocketSession session) async {
    try {
      while (true) {
        final message = await session.receiveJson();
        received.add(message);
        final reply = _answer(session, message);
        if (reply != null) session.sendJson(reply);
      }
    } on StateError {
      // The socket closed: the end of one request, or test teardown.
    } finally {
      _helperSubscribers.remove(session);
    }
  }

  _Json? _answer(MockWebSocketSession session, _Json message) =>
      switch (message['type']) {
        'resume' => {'type': 'auth_ok'},
        'list_pipelines' => {
          'type': 'pipelines_list',
          'pipelines': [
            fixture['failed_pipeline'],
            fixture['inputs_pipeline'],
            if (offersHelper) fixture['helper_pipeline'],
          ],
        },
        'runs.subscribe' => _subscribe(session, message),
        'runs.list' => _runsList(message),
        'runs.dag' => _dag(message['run_id'] as String),
        'runs.get' => _run(message['run_id'] as String),
        'incidents.list' => _reply(fixture['failed_run'], 'incidents'),
        'runs.fix' => _fix(message),
        'hitl.get' =>
          _gateTurn == 0
              ? _forHelperRun(_reply(_flow, 'hitl_get_chunk'))
              : _reply(_diff, 'hitl_get_chunk_edited'),
        'hitl.review.decide' => _decide(message),
        'runs.cancel' => _cancel(message),
        'runs.continue' => _continue(message),
        'pack_grant_add' => {...message, 'type': 'pack_grant_added'},
        'trigger_pipeline' => {
          'type': 'pipeline_triggered',
          'pipeline_id': message['pipeline_id'],
          'run_id': 'run-new-1',
        },
        _ => null,
      };

  _Json _subscribe(MockWebSocketSession session, _Json message) {
    if (message['scope_id'] == helperRunId) {
      _watches++;
      _helperSubscribers.add(session);
    }
    return {
      'type': 'runs_subscribed',
      'scope': message['scope'],
      'scope_id': message['scope_id'],
    };
  }

  _Json _runsList(_Json message) {
    final helperId = (fixture['helper_pipeline'] as _Json)['id'];
    if (message['pipeline_id'] == helperId) {
      return _reply(_diff, 'helper_runs_list');
    }
    if (_continued) return _reply(fixture['continuation'], 'runs_list');
    final listed = _reply(fixture['failed_run'], 'runs_list');
    return {
      ...listed,
      'runs': [
        for (final run in listed['runs'] as List)
          {
            ...run as _Json,
            'status': runStatus,
            'failure_reason': ?failureReason,
          },
      ],
    };
  }

  _Json _dag(String runId) {
    if (runId == helperRunId) return _reply(_diff, 'helper_dag');
    if (runId == continuationRunId) {
      return _reply(fixture['continuation'], 'dag');
    }
    return _grouped(_reply(fixture['failed_run'], 'dag'));
  }

  _Json _grouped(_Json reply) {
    if (group == null) return reply;
    final dag = reply['dag'] as _Json;
    return {
      ...reply,
      'dag': {
        ...dag,
        'nodes': [
          for (final node in dag['nodes'] as List)
            {...node as _Json, if (node['id'] == _failedNode) 'group': group},
        ],
        'groups': {
          group: {'parent': null},
        },
      },
    };
  }

  _Json _run(String runId) {
    if (runId == continuationRunId) {
      return _reply(fixture['continuation'], 'run');
    }
    if (runId != helperRunId) return _reply(fixture['failed_run'], 'run');
    if (_watches == 1 && dropFirstWatch) {
      // The connection drops while the helper is at work.
      for (final session in [..._helperSubscribers]) {
        session.close();
      }
    }
    if (_approved && flow == 'diff') return _reply(_diff, 'run_completed');
    if (_approved) return _reply(_flow, 'run_ended');
    final atGate = _reply(_diff, 'run_at_gate');
    return {
      ...atGate,
      'run': {
        ...atGate['run'] as _Json,
        'id': helperRunId,
        if (_cancelled) 'status': 'cancelled',
      },
    };
  }

  _Json _forHelperRun(_Json chunk) => {
    ...chunk,
    'node_run_id': _reply(_diff, 'hitl_get_chunk')['node_run_id'],
  };

  _Json _fix(_Json message) {
    if (!knowsVerb) {
      return {
        ...fixture['unknown_verb'] as _Json,
        'message': "Unknown message type: 'runs.fix'",
      };
    }
    if (failedNodes > 1 && message['node_id'] == null) {
      return fixture['node_required'] as _Json;
    }
    return {
      ..._reply(_flow, 'runs_fix_ok'),
      'run_id': message['run_id'],
      'node_id': message['node_id'] ?? _failedNode,
    };
  }

  _Json _decide(_Json message) {
    final approved = message['decision'] == 'approved';
    if (approved) {
      _approved = true;
    } else {
      _gateTurn = 1;
    }
    Future<void>.delayed(
      Duration.zero,
      () => _push(
        approved
            ? _reply(_diff, 'run_state_changed_completed')
            : _reply(_diff, 'hitl_pending_edited'),
      ),
    );
    return _reply(_diff, approved ? 'decide_approve_ok' : 'decide_edit_ok');
  }

  _Json _cancel(_Json message) {
    _cancelled = true;
    return {
      ..._reply(fixture['explain'], 'runs_cancel_ok'),
      'run_id': message['run_id'],
    };
  }

  _Json _continue(_Json message) {
    if (message['accept_workspace_changes'] != true) {
      return fixture['workspace_changed'] as _Json;
    }
    _continued = true;
    return fixture['runs_continue_ok'] as _Json;
  }

  void _push(_Json event) {
    for (final session in [..._helperSubscribers]) {
      session.sendJson({...event, 'run_id': helperRunId});
    }
  }
}

Future<Widget> _app(
  _Wire wire, {
  Pipeline? pipeline,
  Project project = _project,
}) async {
  final server = await MockServer.start();
  server.respondTo(
    '/health',
    (_) => const MockResponse(body: '{"status":"ok"}'),
  );
  server.respondToWebSocket('/', wire.serve);
  addTearDown(server.stop);

  final shown = pipeline ?? wire.pipeline('failed_pipeline');
  final run = wire.failedRun;
  // Listed as running so that the sidebar has a row to open the monitor from;
  // the monitor reads the run itself from the server.
  final listed = PipelineRun(
    id: run.id,
    runNumber: run.runNumber,
    branch: run.branch,
    status: 'running',
    startedAt: run.startedAt,
  );
  return ArtalizedApp(
    runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
      pipelinesByProject: {
        'proj-1': [shown],
      },
      runsByPipeline: {
        shown.id: [listed],
      },
    ),
    incidentsApiServiceFactory: () => FakeIncidentsApiService(),
    authClient: FakeAuthClient(),
    initialServerUrl: server.url,
    connectionPollInterval: const Duration(milliseconds: 200),
    connectionRequestTimeout: const Duration(seconds: 1),
    projectApiService: FakeProjectApiService(initialProjects: [project]),
    pipelineApiService: FakePipelineApiService(initialPipelines: [shown]),
    pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
      initialPipelines: [shown],
      initialRunning: [RunningRunSummary(pipelineId: shown.id, run: listed)],
    ),
  );
}

Future<void> _openFailedRun(
  WidgetTester tester,
  _Wire wire, {
  Pipeline? pipeline,
  Project project = _project,
}) async {
  await tester.pumpWidget(
    await _app(wire, pipeline: pipeline, project: project),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await openProjectInShell(tester);
  await openRunMonitorFromSidebar(tester, wire.failedRun.id);
  await _waitFor(tester, find.byKey(DagNodeWidget.nodeKey(_failedNode)));
}

Future<void> _waitFor(WidgetTester tester, Finder finder) => pumpUntil(
  tester,
  () => finder.evaluate().isNotEmpty,
  description: '$finder',
  timeout: const Duration(seconds: 15),
);

Future<void> _tap(WidgetTester tester, Key key) async {
  await _waitFor(tester, find.byKey(key));
  await tester.ensureVisible(find.byKey(key));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byKey(key));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _askFromBanner(WidgetTester tester) =>
    _tap(tester, RunFixButton.bannerKey);

Future<void> _askFromCard(WidgetTester tester) async {
  final button = find.byKey(RunFixButton.cardKey(_failedNode));
  await _waitFor(tester, button);
  await fitDagToView(tester);
  await tester.tap(button);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _askFromDetailPanel(WidgetTester tester) async {
  await selectDagNode(tester, _failedNode);
  await openInspectorTab(tester, 'Output');
  await _tap(tester, RunFixButton.detailKey);
}

void _expectNotOffered() {
  expect(find.text(RunFixButton.askLabel), findsNothing);
}

String _textOf(WidgetTester tester, Key key) =>
    tester.widget<SelectableText>(find.byKey(key)).data!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('propose, edit, approve and continue', () {
    for (final (surface, ask, nodeId) in [
      ('failure banner', _askFromBanner, null),
      ('failed node card', _askFromCard, _failedNode),
      ('failed node detail panel', _askFromDetailPanel, _failedNode),
    ]) {
      testWidgets('from the $surface', (tester) async {
        final wire = _Wire();
        await _openFailedRun(tester, wire);
        await ask(tester);

        await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
        expect(wire.sent('runs.fix'), [
          {
            'type': 'runs.fix',
            'project_id': 'proj-1',
            'run_id': wire.failedRun.id,
            'node_id': ?nodeId,
          },
        ]);
        expect(find.text('Fix proposed'), findsOneWidget);
        expect(
          _textOf(tester, RunFixPanel.causeKey),
          contains('deliberately broken marker'),
        );
        expect(find.text('- TARGET = "DEMO-BROKEN"'), findsOneWidget);
        expect(find.text('+ TARGET = "DEMO-FIXED"'), findsOneWidget);

        await _tap(tester, RunFixPanel.editKey);
        final field = find.byKey(RunFixPanel.editFieldKey);
        final proposed = tester.widget<TextField>(field).controller!.text;
        expect(proposed, contains('def main() -> int:'));
        final edited = proposed.replaceFirst(
          'def main',
          '# edited by hand\ndef main',
        );
        await tester.enterText(field, edited);
        await _tap(tester, RunFixPanel.submitEditKey);
        await _waitFor(tester, find.text('+ # edited by hand'));
        final edit = wire.sent('hitl.review.decide').single;
        expect(edit['decision'], 'rejected');
        expect(jsonDecode(edit['feedback'] as String), {
          'edited_content': edited,
        });

        await _tap(tester, RunFixPanel.approveKey);
        await _waitFor(tester, find.byKey(RunFixPanel.continueKey));
        expect(wire.sent('hitl.review.decide').last['decision'], 'approved');
        expect(find.text('Fix applied to scripts/deploy.py.'), findsOneWidget);
        expect(wire.sent('runs.continue'), isEmpty);

        await _tap(tester, RunFixPanel.continueKey);
        await pumpUntil(
          tester,
          () => pagesOf(tester).activePage?.runId == wire.continuationRunId,
          description: 'the continuation in the run monitor',
        );
        expect(wire.sent('runs.continue').single, {
          'type': 'runs.continue',
          'project_id': 'proj-1',
          'run_id': wire.failedRun.id,
          'accept_workspace_changes': true,
        });
        await _waitFor(tester, find.byKey(DagNodeWidget.nodeKey('announce')));
        expect(find.byKey(RunFixPanel.panelKey), findsNothing);
        expect(
          find.byKey(PipelineMonitorScreen.runFailureBannerKey),
          findsNothing,
        );
        expect(wire.sent('runs.cancel'), isEmpty);
      });
    }
  });

  testWidgets('Reject applies nothing and ends the helper run', (tester) async {
    final wire = _Wire();
    await _openFailedRun(tester, wire);
    await _askFromBanner(tester);
    await _tap(tester, RunFixPanel.rejectKey);
    await pumpUntil(
      tester,
      () => wire.sent('runs.cancel').isNotEmpty,
      description: 'runs.cancel',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(RunFixPanel.panelKey), findsNothing);
    expect(wire.sent('runs.cancel').single['run_id'], wire.helperRunId);
    expect(wire.sent('hitl.review.decide'), isEmpty);
    expect(find.text(RunFixButton.askLabel), findsWidgets);
  });

  testWidgets('closing the panel with the back key applies nothing', (
    tester,
  ) async {
    final wire = _Wire();
    await _openFailedRun(tester, wire);
    await _askFromBanner(tester);
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
    await tester.binding.handlePopRoute();
    await pumpUntil(
      tester,
      () => wire.sent('runs.cancel').isNotEmpty,
      description: 'runs.cancel',
    );
    expect(wire.sent('hitl.review.decide'), isEmpty);
  });

  testWidgets('the helper run opens in the monitor and the proposal waits', (
    tester,
  ) async {
    final wire = _Wire();
    await _openFailedRun(tester, wire);
    await _askFromBanner(tester);
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
    await _tap(tester, RunFixPanel.openHelperRunKey);
    await pumpUntil(
      tester,
      () => pagesOf(tester).activePage?.runId == wire.helperRunId,
      description: 'the helper run in the run monitor',
    );
    await _waitFor(tester, find.byKey(DagNodeWidget.nodeKey('propose')));
    expect(wire.sent('runs.cancel'), isEmpty);

    await pagesOf(tester).goBack();
    await _waitFor(tester, find.byKey(RunFixButton.bannerKey));
    expect(find.text(RunFixButton.returnLabel), findsWidgets);
    await _askFromBanner(tester);
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
    expect(wire.sent('runs.fix'), hasLength(1));
  });

  group('the helper is not offered', () {
    testWidgets('by a server without it', (tester) async {
      final wire = _Wire(offersHelper: false);
      await _openFailedRun(tester, wire);
      await pumpUntil(
        tester,
        () => wire.sent('list_pipelines').isNotEmpty,
        description: 'the helper lookup',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(PipelineMonitorScreen.runFailureBannerKey),
        findsOneWidget,
      );
      _expectNotOffered();
    });

    for (final status in ['completed', 'cancelled', 'incomplete']) {
      testWidgets('for a run that ended $status', (tester) async {
        final wire = _Wire(runStatus: status);
        await _openFailedRun(tester, wire);
        await tester.pump(const Duration(milliseconds: 500));
        _expectNotOffered();
        expect(wire.sent('list_pipelines'), isEmpty);
      });
    }

    testWidgets('for a run of the helper itself', (tester) async {
      final wire = _Wire();
      await _openFailedRun(
        tester,
        wire,
        pipeline: Pipeline(
          id: wire.pipeline('failed_pipeline').id,
          pipelineConfig: wire.pipeline('helper_pipeline').pipelineConfig,
          status: 'registered',
          userInvocable: false,
        ),
      );
      await pumpUntil(
        tester,
        () => wire.sent('list_pipelines').isNotEmpty,
        description: 'the helper lookup',
      );
      await tester.pump(const Duration(milliseconds: 500));
      _expectNotOffered();
    });

    testWidgets('again once the server turns out not to know the verb', (
      tester,
    ) async {
      final wire = _Wire(knowsVerb: false);
      await _openFailedRun(tester, wire);
      await _askFromBanner(tester);
      await _waitFor(tester, find.byKey(RunFixPanel.errorKey));
      expect(
        _textOf(tester, RunFixPanel.errorKey),
        'This server does not support the AI helper for failed runs',
      );
      await _tap(tester, RunFixPanel.closeKey);
      await tester.pumpAndSettle();
      _expectNotOffered();
    });
  });

  testWidgets('a run without a Claude login is allowed one and continued', (
    tester,
  ) async {
    final wire = _Wire(failureReason: _missingLogin);
    await _openFailedRun(tester, wire);

    await _waitFor(tester, find.byKey(ClaudeLoginButton.buttonKey));
    expect(find.byKey(RunFixButton.bannerKey), findsNothing);
    await _tap(tester, ClaudeLoginButton.buttonKey);
    await _tap(tester, ClaudeLoginDialog.allowAndContinueKey);
    await pumpUntil(
      tester,
      () => pagesOf(tester).activePage?.runId == wire.continuationRunId,
      description: 'the continuation in the run monitor',
    );

    expect(wire.sent('pack_grant_add').single, {
      'type': 'pack_grant_add',
      'capability': 'oauth_session',
      'pack': 'acme/tools',
    });
    expect(wire.sent('runs.continue').single['run_id'], wire.failedRun.id);
  });

  testWidgets('somebody who is not the owner is offered no login', (
    tester,
  ) async {
    await _openFailedRun(
      tester,
      _Wire(failureReason: _missingLogin),
      project: _sharedProject,
    );

    await _waitFor(
      tester,
      find.byKey(PipelineMonitorScreen.runFailureBannerKey),
    );
    expect(find.byKey(ClaudeLoginButton.buttonKey), findsNothing);
  });

  testWidgets('a run that failed for another reason offers no login', (
    tester,
  ) async {
    await _openFailedRun(tester, _Wire());

    await _waitFor(tester, find.byKey(RunFixButton.bannerKey));
    expect(find.byKey(ClaudeLoginButton.buttonKey), findsNothing);
  });

  group('the other answers of the helper', () {
    testWidgets('corrected inputs start a new run with them', (tester) async {
      final wire = _Wire(flow: 'inputs');
      await _openFailedRun(tester, wire);
      await _askFromBanner(tester);
      await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
      expect(find.text('count = 3'), findsOneWidget);
      expect(find.byKey(RunFixPanel.editKey), findsNothing);
      await _tap(tester, RunFixPanel.approveKey);
      await _waitFor(tester, find.byKey(RunFixPanel.startNewRunKey));
      expect(find.byKey(RunFixPanel.continueKey), findsNothing);
      await _tap(tester, RunFixPanel.startNewRunKey);
      await pumpUntil(
        tester,
        () => pagesOf(tester).activePage?.runId == 'run-new-1',
        description: 'the new run in the run monitor',
      );
      expect(wire.sent('trigger_pipeline').single, {
        'type': 'trigger_pipeline',
        'pipeline_id': wire.pipeline('inputs_pipeline').id,
        'inputs': {'count': '3'},
        'binding_profile': 'mock',
      });
    });

    testWidgets('a capability grant shows the owner\'s command', (
      tester,
    ) async {
      const command = 'artalized pack grant --capability network --pack demo';
      final wire = _Wire(flow: 'grant');
      await _openFailedRun(tester, wire);
      await _askFromBanner(tester);
      await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
      expect(_textOf(tester, RunFixPanel.commandKey), command);
      await _tap(tester, RunFixPanel.approveKey);
      await _waitFor(tester, find.byKey(RunFixPanel.startNewRunKey));
      expect(_textOf(tester, RunFixPanel.commandKey), command);
      expect(find.text('Approved. No file was changed.'), findsOneWidget);
    });

    testWidgets('an explanation offers nothing to approve', (tester) async {
      final wire = _Wire(flow: 'explain');
      await _openFailedRun(tester, wire);
      await _askFromBanner(tester);
      await _waitFor(tester, find.text('Explanation only'));
      expect(
        _textOf(tester, RunFixPanel.causeKey),
        contains('external service'),
      );
      expect(find.byKey(RunFixPanel.approveKey), findsNothing);
      await pumpUntil(
        tester,
        () => wire.sent('runs.cancel').isNotEmpty,
        description: 'runs.cancel',
      );
      expect(wire.sent('hitl.review.decide'), isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(RunFixPanel.causeKey), findsOneWidget);
    });

    testWidgets('several failed nodes are chosen from', (tester) async {
      final wire = _Wire(failedNodes: 2);
      await _openFailedRun(tester, wire);
      await _askFromBanner(tester);
      await _tap(tester, RunFixPanel.nodeChoiceKey(_failedNode));
      await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
      expect(wire.sent('runs.fix').last['node_id'], _failedNode);
    });
  });

  for (final (renderer, prepare) in [
    ('canvas', fitDagToView),
    ('list', useListRenderer),
  ]) {
    testWidgets('a failed node in a closed group is handed over ($renderer)', (
      tester,
    ) async {
      const group = 'Release';
      final wire = _Wire(group: group);
      await _openFailedRun(tester, wire);
      final card = find.byKey(RunFixButton.cardKey(_failedNode));
      final groupCard = find.byKey(DagGroupWidget.groupKey(group));
      // The group opens by itself because a node in it failed; close it.
      await _waitFor(tester, card);
      await prepare(tester);
      await tester.tap(groupCard);
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      // The banner does not depend on the graph.
      await _askFromBanner(tester);
      await _tap(tester, RunFixPanel.rejectKey);
      await tester.pumpAndSettle();
      expect(wire.sent('runs.fix'), hasLength(1));

      // The closed group shows the failure and opens onto the node's button.
      expect(
        find.descendant(of: groupCard, matching: find.text('Failed')),
        findsOneWidget,
      );
      await tester.tap(groupCard);
      await tester.pumpAndSettle();
      // The open group reaches below the fold.
      await tester.drag(
        find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(card);
      await pumpUntil(
        tester,
        () => wire.sent('runs.fix').length == 2,
        description: 'the hand-over of the node',
      );
      expect(wire.sent('runs.fix').last['node_id'], _failedNode);
    });
  }

  testWidgets('a connection lost while the helper works is taken up again', (
    tester,
  ) async {
    final wire = _Wire(dropFirstWatch: true);
    await _openFailedRun(tester, wire);
    await _askFromBanner(tester);
    await _waitFor(tester, find.text('Connection lost. Reconnecting...'));
    await _waitFor(tester, find.byKey(RunFixPanel.approveKey));
  });

  testWidgets('on a phone the whole path works from the node page', (
    tester,
  ) async {
    final wire = _Wire();
    await pumpCompactApp(tester, await _app(wire));
    await tester.tap(
      find.descendant(
        of: find.byKey(CompactRunsView.activeRowKey(wire.failedRun.id)),
        matching: find.text('Open'),
      ),
    );
    await tester.pumpAndSettle();
    final node = find.byKey(DagNodeWidget.nodeKey(_failedNode));
    await _waitFor(tester, node);
    // The graph is taller than a phone; the failed node starts below the fold.
    await tester.drag(
      find.byKey(PipelineMonitorScreen.dagOverviewViewKey),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    await tester.tap(node);
    await tester.pumpAndSettle();
    await _tap(tester, RunFixButton.detailKey);
    await _tap(tester, RunFixPanel.approveKey);
    await _tap(tester, RunFixPanel.continueKey);
    await pumpUntil(
      tester,
      () => wire.sent('runs.dag').last['run_id'] == wire.continuationRunId,
      description: 'the continuation in the run monitor',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(MonitorCockpitBody.inspectorPageKey), findsNothing);
    expect(find.byType(PipelineMonitorScreen), findsOneWidget);
  });
}
