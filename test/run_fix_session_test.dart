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
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/models/run_fix.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-134: what a hand-over does when things do not go to plan, and when the
// server does not offer the helper. The path through a real wire is
// integration_test/req_ui_134_test.dart.

const _helper = Pipeline(
  id: 'pipe-helper',
  pipelineConfig: runFixHelperPipelineConfig,
  status: 'registered',
  userInvocable: false,
);
const _failed = Pipeline(
  id: 'pipe-1',
  pipelineConfig: 'release.yaml',
  status: 'registered',
);

RunFixDocument _document(Map<String, dynamic> json) =>
    RunFixDocument.parseProposal(jsonEncode({'proposal': jsonEncode(json)}))!;

final _diff = _document({
  'label': 'fix_proposed',
  'cause': 'A typo.',
  'remedy': {'kind': 'diff', 'file': 'a.py', 'diff': '@@ -1 +1 @@\n-a\n+b\n'},
  'proposed_content': 'b\n',
});

class _FakeService implements RunFixApiService {
  Pipeline? helper = _helper;
  Object? lookupError;
  Object? startError;
  Object? decideError;
  Object? cancelError;
  Object? continueError;
  Completer<void>? startGate;
  final List<String?> startedNodes = [];
  final List<String> calls = [];
  StreamController<RunFixEvent> events = StreamController<RunFixEvent>();

  @override
  Future<Pipeline?> findHelper(String projectId) async {
    if (lookupError case final error?) throw error;
    return helper;
  }

  @override
  Future<({String helperRunId, String nodeId})> start({
    required String projectId,
    required String runId,
    String? nodeId,
  }) async {
    startedNodes.add(nodeId);
    await startGate?.future;
    if (startError case final error?) throw error;
    return (helperRunId: 'helper-1', nodeId: nodeId ?? 'deploy');
  }

  @override
  Stream<RunFixEvent> watch({
    required String projectId,
    required String helperRunId,
  }) => events.stream;

  @override
  Future<void> approve(String helperRunId, String nodeRunId) async {
    if (decideError case final error?) throw error;
    calls.add('approve');
  }

  @override
  Future<void> submitEdit(String run, String gate, String content) async {
    if (decideError case final error?) throw error;
    calls.add('edit:$content');
  }

  @override
  Future<void> cancel({
    required String projectId,
    required String helperRunId,
  }) async {
    if (cancelError case final error?) throw error;
    calls.add('cancel:$helperRunId');
  }

  @override
  Future<String> continueRun({
    required String projectId,
    required String runId,
  }) async {
    if (continueError case final error?) throw error;
    calls.add('continue:$runId');
    return 'run-2';
  }

  @override
  Future<({Pipeline pipeline, String runId})> startNewRun({
    required String projectId,
    required RunFixNewTrigger trigger,
    String? bindingProfile,
  }) async => (pipeline: _failed, runId: 'run-3');
}

RunFixSession _session(_FakeService service, {String? nodeId}) => RunFixSession(
  service: service,
  helperPipeline: _helper,
  projectId: 'p',
  runId: 'run-1',
  nodeId: nodeId,
);

Future<RunFixSession> _atProposal(
  _FakeService service, [
  RunFixDocument? proposal,
]) async {
  final session = _session(service);
  await session.start();
  service.events.add(
    RunFixProposalReady(proposal: proposal, nodeRunId: 'gate-1'),
  );
  await pumpEventQueue();
  return session;
}

void main() {
  group('RunFixSession', () {
    test('a run with several failed nodes asks which one', () async {
      final service = _FakeService()
        ..startError = RunFixApiException(
          'Name the node to fix',
          code: 'node_required',
          failedNodes: ['a', 'b'],
        );
      final session = _session(service);
      await session.start();
      expect(session.state, RunFixState.choosingNode);
      expect(session.failedNodes, ['a', 'b']);

      service.startError = null;
      await session.chooseNode('b');
      expect(service.startedNodes, [null, 'b']);
      expect(session.nodeId, 'b');
    });

    test('a failed run with no failed node says why it cannot help', () async {
      final service = _FakeService()
        ..startError = RunFixApiException(
          'no failed node',
          code: 'node_required',
        );
      final session = _session(service);
      await session.start();
      expect(session.state, RunFixState.failed);
      expect(session.message, 'no failed node');
    });

    test('an unreadable or incomplete proposal is never approved', () async {
      for (final proposal in [
        null,
        _document({'label': 'fix_proposed', 'cause': 'c'}),
      ]) {
        final service = _FakeService();
        final session = await _atProposal(service, proposal);
        expect(session.state, RunFixState.proposal);
        await session.approve();
        expect(service.calls, isEmpty);
        expect(session.state, RunFixState.proposal);
      }
    });

    test('an explanation ends the helper run and stays readable', () async {
      final service = _FakeService();
      final session = await _atProposal(
        service,
        _document({'label': 'explanation_only', 'cause': 'The network.'}),
      );
      service.events.add(const RunFixCancelled());
      await pumpEventQueue();
      expect(service.calls, ['cancel:helper-1']);
      expect(session.state, RunFixState.explained);
      expect(session.proposal!.cause, 'The network.');
    });

    test('declining while the helper is being started cancels it', () async {
      final service = _FakeService()..startGate = Completer<void>();
      final session = _session(service);
      final starting = session.start();
      await session.decline();
      service.startGate!.complete();
      await starting;
      expect(service.calls, ['cancel:helper-1']);
      expect(session.state, RunFixState.cancelled);
    });

    test('nothing is declined once the fix was approved', () async {
      final service = _FakeService();
      final session = await _atProposal(service, _diff);
      await session.approve();
      expect(await session.decline(), isNull);
      expect(service.calls, ['approve']);
      expect(session.state, RunFixState.applying);
    });

    test(
      'a decision that did not reach the server leaves the proposal open',
      () async {
        final service = _FakeService()
          ..decideError = RunFixApiException('Could not reach the server');
        final session = await _atProposal(service, _diff);
        await session.approve();
        expect(session.state, RunFixState.proposal);
        expect(session.message, 'Could not reach the server');
        await session.submitEdit('x');
        expect(session.state, RunFixState.proposal);
      },
    );

    test('a failed cancel is reported', () async {
      final service = _FakeService();
      final session = await _atProposal(service, _diff);
      service.cancelError = RunFixApiException('gone');
      expect(await session.decline(), 'gone');
    });

    test(
      'a refused continuation keeps the offer and shows the refusal',
      () async {
        final service = _FakeService()
          ..continueError = RunFixApiException('worktree is held');
        final session = await _atProposal(service, _diff);
        expect(await session.continueRun(), isNull);
        expect(session.message, 'worktree is held');
        expect(session.startingRun, isFalse);
      },
    );

    test(
      'a lost connection shows until the helper is heard of again',
      () async {
        final service = _FakeService();
        final session = _session(service);
        await session.start();
        service.events.add(const RunFixReconnecting());
        await pumpEventQueue();
        expect(session.reconnecting, isTrue);
        service.events.add(const RunFixProgress(null));
        await pumpEventQueue();
        expect(session.reconnecting, isFalse);
      },
    );
  });

  group('RunFixSessions', () {
    test('a server without the helper offers nothing', () async {
      final service = _FakeService()..helper = null;
      final sessions = RunFixSessions(service);
      await sessions.refreshAvailability('p');
      expect(sessions.helperOf('p'), isNull);
    });

    test('a failed lookup offers nothing and throws nothing', () async {
      final service = _FakeService()..lookupError = RunFixApiException('down');
      final sessions = RunFixSessions(service);
      await sessions.refreshAvailability('p');
      expect(sessions.helperOf('p'), isNull);
    });

    test(
      'a server that turns out not to know runs.fix stops being offered',
      () async {
        final service = _FakeService();
        final sessions = RunFixSessions(service);
        await sessions.refreshAvailability('p');
        expect(sessions.helperOf('p'), _helper);

        service.startError = RunFixApiException(
          'unsupported',
          code: RunFixApiException.codeUnsupported,
        );
        final session = sessions.openOrStart(
          helper: _helper,
          projectId: 'p',
          runId: 'run-1',
        );
        await pumpEventQueue();
        sessions.release(session);
        expect(sessions.helperOf('p'), isNull);

        sessions.clear();
        await sessions.refreshAvailability('p');
        expect(sessions.helperOf('p'), _helper, reason: 'another server');
      },
    );

    test('an open hand-over is returned to, a declined one is not', () async {
      final service = _FakeService();
      final sessions = RunFixSessions(service);
      RunFixSession open() =>
          sessions.openOrStart(helper: _helper, projectId: 'p', runId: 'run-1');
      final first = open();
      await pumpEventQueue();
      expect(open(), same(first));
      expect(sessions.openSession('run-1', nodeId: 'deploy'), same(first));
      expect(sessions.openSession('run-1', nodeId: 'other'), isNull);

      await first.decline();
      sessions.release(first);
      service.events = StreamController<RunFixEvent>();
      expect(open(), isNot(same(first)));
    });
  });

  group('RunFixPanel', () {
    Future<void> pump(WidgetTester tester, RunFixSession session) =>
        tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: RunFixPanel(session: session, failedPipeline: _failed),
            ),
          ),
        );

    for (final (description, proposal) in [
      ('unreadable', null),
      (
        'of an unknown kind',
        _document({
          'label': 'fix_proposed',
          'cause': 'c',
          'remedy': {'kind': 'teleport'},
        }),
      ),
    ]) {
      testWidgets('a proposal $description offers no Approve', (tester) async {
        final session = await tester.runAsync(
          () => _atProposal(_FakeService(), proposal),
        );
        await pump(tester, session!);
        expect(find.byKey(RunFixPanel.incompleteKey), findsOneWidget);
        expect(find.byKey(RunFixPanel.approveKey), findsNothing);
        expect(find.byKey(RunFixPanel.rejectKey), findsOneWidget);
      });
    }

    testWidgets('Approve comes with the cause and the diff', (tester) async {
      final session = await tester.runAsync(
        () => _atProposal(_FakeService(), _diff),
      );
      await pump(tester, session!);
      expect(find.text('A typo.'), findsOneWidget);
      expect(find.text('- a'), findsOneWidget);
      expect(find.text('+ b'), findsOneWidget);
      expect(find.byKey(RunFixPanel.approveKey), findsOneWidget);

      await tester.tap(find.byKey(RunFixPanel.editKey));
      await tester.pump();
      expect(
        find.byKey(RunFixPanel.approveKey),
        findsNothing,
        reason: 'an unsent edit is not what approving would apply',
      );
    });
  });
}
