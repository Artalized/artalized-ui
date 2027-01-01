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

// Guards the offline demo's REQ-PIPELINE-059 surface: the demo monitor fake
// must expose an interactive agent node whose fetchThreadHistory carries both
// a resolved dialogue AND reasoning/tool-call chunks, so the offline demo
// build can show the "Show reasoning" toggle and its gated panel without a
// live server.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('demo monitor DAG surfaces an interactive agent node', () async {
    final service = DemoPipelineMonitorApiService();
    final dag = await service.getDag('demo-run-12345678');

    final node = dag.nodes.where((node) => node.id == 'concierge').firstOrNull;
    expect(node, isNotNull);
    expect(node!.kind, DagNodeKind.agent);
    expect(node.interactive, isTrue);
    expect(node.separatesReasoning, isTrue);

    service.dispose();
  });

  test('fetchThreadHistory for the interactive node replays a resolved '
      'dialogue and reasoning/tool-call chunks', () async {
    final service = DemoPipelineMonitorApiService();
    final history = await service.fetchThreadHistory(
      'demo-run-12345678',
      'concierge',
    );

    expect(history.turns, hasLength(2));
    expect(history.turns[0].response, 'Kyoto');
    expect(history.turns[1].response, 'Late October');

    expect(history.outputChunks, isNotEmpty);
    expect(
      history.outputChunks.any(
        (chunk) => chunk.content.startsWith('[thinking] '),
      ),
      isTrue,
      reason: 'at least one chunk demonstrates the ThinkingSegment routing',
    );

    service.dispose();
  });

  testWidgets('the interactive+streaming demo node renders the Show reasoning '
      'toggle, gating a separate panel', (tester) async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NodeThreadView(
            runId: 'demo-run-12345678',
            nodeId: 'concierge',
            monitorService: service,
            initialStatus: NodeRunStatus.succeeded,
            manageSubscription: false,
            separateReasoning: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The conversation renders; no reasoning interleaved in the timeline.
    expect(find.byKey(NodeThreadView.promptBlockKey), findsWidgets);
    expect(find.byKey(NodeThreadView.outputBlockKey), findsNothing);
    expect(find.byKey(NodeThreadView.thinkingBlockKey), findsNothing);

    // The toggle is present because reasoning was actually emitted.
    expect(find.byKey(NodeThreadView.showReasoningToggleKey), findsOneWidget);
    expect(find.byKey(NodeThreadView.reasoningPanelKey), findsNothing);

    await tester.tap(find.byKey(NodeThreadView.showReasoningToggleKey));
    await tester.pumpAndSettle();

    expect(find.byKey(NodeThreadView.reasoningPanelKey), findsOneWidget);
    expect(find.byKey(NodeThreadView.thinkingBlockKey), findsWidgets);

    // Any NodeThreadController subscribes to the shared `outputChunks`
    // stream, which lazily starts the unrelated `narrate` node's simulated
    // timer-driven stream on first access (DemoPipelineMonitorApiService).
    // Drain it so no timer is still pending when the test ends.
    await tester.pump(const Duration(seconds: 3));
  });
}
