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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-SERVER-039 AC-004 widget tests for the node-history screen.

class _RecordingSource with MonitorNodeHistorySource {
  _RecordingSource({this.composition});

  final NodePrefixComposition? composition;
  final listCalls = <Map<String, Object>>[];
  final cursors = <String?>[];
  final detailRequests = <String>[];

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async {
    listCalls.add(filters);
    cursors.add(cursor);
    if (cursor == null) {
      return const NodeHistoryPage(
        executions: [
          NodeExecutionSummary(
            nodeRunId: 'nr-2',
            runId: 'run-2',
            status: 'failed',
            attempt: 2,
            totalTokens: 90,
            definitionHash:
                'abcdef123456abcdef123456abcdef123456abcdef123456abcdef123456abcd',
          ),
        ],
        nextCursor: 'cur-2',
      );
    }
    return const NodeHistoryPage(
      executions: [
        NodeExecutionSummary(nodeRunId: 'nr-1', runId: 'run-1', status: 'ok'),
      ],
    );
  }

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    detailRequests.add(nodeRunId);
    return NodeExecutionDetail(
      summary: const NodeExecutionSummary(
        nodeRunId: 'nr-2',
        runId: 'run-2',
        status: 'failed',
      ),
      inputs: {'topic': 'x'},
      output: 'result text',
      failureReason: 'boom',
      failureDiagnostic: 'trace text',
      turns: const [
        NodeHistoryTurn(turnIndex: 0, source: 'main', outputTokens: 7),
        NodeHistoryTurn(turnIndex: 1, source: 'Agent', outputTokens: 9),
        NodeHistoryTurn(
          turnIndex: 0,
          outputTokens: 5,
          subAgentToolUseId: 'toolu_1',
          subAgentType: 'general-purpose',
          subAgentParentTurnIndex: 1,
        ),
        NodeHistoryTurn(turnIndex: 2, source: 'Bash', outputTokens: 11),
      ],
      prefixComposition: composition,
    );
  }

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async =>
      const NodeHistoryStorage();
}


// REQ-PIPELINE-108: a history source that also serves node replay.
class _ReplaySource extends _RecordingSource with MonitorNodeReplaySource {
  _ReplaySource({this.failure});

  final Object? failure;
  final launches = <List<Object?>>[];

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) async {
    launches.add([nodeRunId, samples, patchPrompt, patchAssets]);
    if (failure != null) {
      throw failure!;
    }
    return const NodeReplayLaunch(
      replayRunId: 'run-r',
      comparisonId: 'cmp-1',
    );
  }

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) =>
      throw UnimplementedError();

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) =>
      throw UnimplementedError();
}

Future<void> _pumpReplay(
  WidgetTester tester,
  _ReplaySource source, {
  void Function(BuildContext, NodeReplayLaunch)? onLaunched,
  NodeReplayDefinitionLoader? loader,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: NodeHistoryScreen(
        source: source,
        identity: 'pack:pipe/node',
        onReplayLaunched: onLaunched,
        replayDefinitionLoader: loader,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<_RecordingSource> _pump(
  WidgetTester tester, {
  NodePrefixComposition? composition,
}) async {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _RecordingSource(composition: composition);
  await tester.pumpWidget(
    MaterialApp(
      home: NodeHistoryScreen(source: source, identity: 'pack:pipe/node'),
    ),
  );
  await tester.pumpAndSettle();
  return source;
}

void main() {
  test('filter text maps to typed wire values and blanks are dropped', () {
    expect(NodeHistoryScreen.parseFilterValue('status', ' failed '), 'failed');
    expect(NodeHistoryScreen.parseFilterValue('sub_run_depth', '2'), 2);
    expect(NodeHistoryScreen.parseFilterValue('min_tokens', '10'), 10);
    expect(NodeHistoryScreen.parseFilterValue('max_duration_seconds', '1.5'), 1.5);
    expect(NodeHistoryScreen.parseFilterValue('status', '  '), isNull);
    expect(NodeHistoryScreen.parseFilterValue('min_tokens', 'abc'), isNull);
  });

  testWidgets('offers a field for every AC-002 filter', (tester) async {
    await _pump(tester);

    for (final name in NodeHistoryScreen.filterLabels.keys) {
      expect(find.byKey(NodeHistoryScreen.filterFieldKey(name)), findsOneWidget);
    }
    expect(NodeHistoryScreen.filterLabels.length, 13);
  });

  testWidgets('applying filters re-queries with the typed values', (
    tester,
  ) async {
    final source = await _pump(tester);

    await tester.enterText(
      find.byKey(NodeHistoryScreen.filterFieldKey('status')),
      'failed',
    );
    await tester.enterText(
      find.byKey(NodeHistoryScreen.filterFieldKey('min_tokens')),
      '50',
    );
    await tester.tap(find.byKey(NodeHistoryScreen.applyKey));
    await tester.pumpAndSettle();

    expect(source.listCalls.last, {'status': 'failed', 'min_tokens': 50});
    expect(source.cursors.last, isNull);
  });

  testWidgets('each row shows the short definition hash the filter accepts', (
    tester,
  ) async {
    await _pump(tester);
    // Regression: rows omitted the hash, so the hash filter had no visible value.
    expect(find.textContaining('hash abcdef123456'), findsOneWidget);
    expect(find.textContaining('abcdef123456abcdef'), findsNothing);
  });

  testWidgets('load more pages with the server cursor', (tester) async {
    final source = await _pump(tester);
    expect(find.byKey(NodeHistoryScreen.rowKey('nr-2')), findsOneWidget);

    await tester.tap(find.byKey(NodeHistoryScreen.loadMoreKey));
    await tester.pumpAndSettle();

    expect(source.cursors.last, 'cur-2');
    expect(find.byKey(NodeHistoryScreen.rowKey('nr-1')), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.loadMoreKey), findsNothing);
  });

  testWidgets('selecting an execution shows inputs, output, diagnostic, turns', (
    tester,
  ) async {
    final source = await _pump(tester);

    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    expect(source.detailRequests, ['nr-2']);
    expect(find.byKey(NodeHistoryScreen.detailKey), findsOneWidget);
    expect(find.text('topic: x'), findsOneWidget);
    expect(find.text('result text'), findsOneWidget);
    expect(find.textContaining('trace text'), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.turnTableKey), findsOneWidget);
  });

  testWidgets('lists a sub-agent turn under its dispatching turn, labelled', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    final table = tester.widget<DataTable>(
      find.byKey(NodeHistoryScreen.turnTableKey),
    );
    final labels = [
      for (final row in table.rows) (row.cells[0].child as Text).data,
    ];
    expect(labels, ['0', '1', '1.1', '2']);
    expect(find.text('sub-agent: general-purpose'), findsOneWidget);
  });

  testWidgets('shows the prefix composition with unknown for a null figure', (
    tester,
  ) async {
    await _pump(
      tester,
      composition: const NodePrefixComposition(
        totalTokens: 652,
        instructionFileTokens: 310,
        derivation: {
          'total': 'measured:turn0.input+cache_write+cache_read',
          'instruction_files': 'estimated:chars/4',
        },
      ),
    );
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.turnTableKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.prefixCompositionKey), findsOneWidget);
    expect(find.text('Prefix composition'), findsOneWidget);
    expect(find.text('652'), findsOneWidget);
    expect(find.text('unknown'), findsNWidgets(5));
    expect(find.text('estimated:chars/4'), findsOneWidget);
    expect(
      find.text('measured:turn0.input+cache_write+cache_read'),
      findsOneWidget,
    );
  });

  testWidgets('a detail without a composition renders no composition table', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.turnTableKey), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.prefixCompositionKey), findsNothing);
  });

  testWidgets('a source without replay offers neither the chip nor the action', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeHistoryScreen.includeReplaysKey), findsNothing);
    expect(find.byKey(NodeHistoryScreen.replayButtonKey), findsNothing);
  });

  testWidgets('Include replays sends include_replays only while selected', (
    tester,
  ) async {
    final source = _ReplaySource();
    await _pumpReplay(tester, source);
    expect(source.listCalls.single, isNot(contains('include_replays')));

    await tester.tap(find.byKey(NodeHistoryScreen.includeReplaysKey));
    await tester.pumpAndSettle();
    expect(source.listCalls.last['include_replays'], true);

    await tester.tap(find.byKey(NodeHistoryScreen.includeReplaysKey));
    await tester.pumpAndSettle();
    expect(source.listCalls.last, isNot(contains('include_replays')));
  });

  testWidgets('the Replay action launches and hands the launch to the host', (
    tester,
  ) async {
    final source = _ReplaySource();
    NodeReplayLaunch? opened;
    await _pumpReplay(
      tester,
      source,
      onLaunched: (_, launch) => opened = launch,
    );
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(NodeHistoryScreen.replayButtonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(source.launches.single, ['nr-2', 3, null, null]);
    expect(opened!.replayRunId, 'run-r');
    expect(find.byKey(NodeReplayDialog.launchKey), findsNothing);
  });

  testWidgets('a refused replay shows the reason and does not navigate', (
    tester,
  ) async {
    final source = _ReplaySource(
      failure: PipelineMonitorApiException(
        'snapshot_pruned: pruned',
        code: 'snapshot_pruned',
      ),
    );
    var navigated = false;
    await _pumpReplay(
      tester,
      source,
      onLaunched: (_, _) => navigated = true,
    );
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeHistoryScreen.replayButtonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(find.text('snapshot_pruned: pruned'), findsOneWidget);
    expect(navigated, isFalse);
  });

  testWidgets('a patched launch carries the edited prompt through the screen', (
    tester,
  ) async {
    final source = _ReplaySource();
    await _pumpReplay(
      tester,
      source,
      onLaunched: (_, _) {},
      loader: () async =>
          const NodeReplayDefinition(nodeType: 'agent', prompt: 'old'),
    );
    await tester.tap(find.byKey(NodeHistoryScreen.rowKey('nr-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeHistoryScreen.replayButtonKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(NodeReplayDialog.patchedKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(NodeReplayDialog.promptEditorKey), 'new');
    await tester.tap(find.byKey(NodeReplayDialog.launchKey));
    await tester.pumpAndSettle();

    expect(source.launches.single, ['nr-2', 3, 'new', null]);
  });

  testWidgets('openNodeHistory refuses a service without history', (
    tester,
  ) async {
    late bool opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            opened = openNodeHistory(context, Object(), 'a:b/c');
            return const SizedBox();
          },
        ),
      ),
    );

    expect(opened, isFalse);
  });
}
