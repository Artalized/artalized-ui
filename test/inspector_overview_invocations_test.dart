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

// REQ-PIPELINE-082 AC-004: the Overview tab's per-attempt Invocations
// sub-section, gated on the node actually carrying ledger rows.
void main() {
  Widget harness(DagNode node) {
    return MaterialApp(
      home: Scaffold(
        body: InspectorOverviewTab(node: node, detail: null, selectedRun: null),
      ),
    );
  }

  const invocations = [
    NodeInvocationUsage(
      attemptNumber: 1,
      invocationKind: 'agent_node',
      outcomeStatus: 'error',
      usageReported: true,
      usage: NodeUsage(inputTokens: 150, outputTokens: 40),
      servedModel: 'claude-sonnet-5',
    ),
    NodeInvocationUsage(
      attemptNumber: 1,
      invocationKind: 'output_schema_retry',
      outcomeStatus: 'error',
      usageReported: false,
    ),
    NodeInvocationUsage(
      attemptNumber: 1,
      invocationKind: 'watchdog_recovery',
      outcomeStatus: 'success',
      usageReported: true,
      usage: NodeUsage(inputTokens: 270, outputTokens: 140, reportedCost: 0.009),
      servedModel: 'claude-sonnet-5',
    ),
  ];

  testWidgets(
      'a node with ledger rows shows the Invocations section with one row '
      'per attempt', (tester) async {
    const node = DagNode(
      id: 'plan',
      label: 'Plan',
      kind: DagNodeKind.agent,
      state: DagNodeState.completed,
      invocationCount: 3,
      invocations: invocations,
    );

    await tester.pumpWidget(harness(node));

    expect(find.byKey(InspectorOverviewTab.invocationsSectionKey),
        findsOneWidget);
    expect(find.textContaining('Attempt 1: agent_node · error'), findsOneWidget);
    expect(
        find.textContaining('Attempt 1: output_schema_retry · error'),
        findsOneWidget);
    expect(
        find.textContaining('Attempt 1: watchdog_recovery · success'),
        findsOneWidget);
  });

  testWidgets(
      'an invocation whose tool reported nothing shows "not reported", '
      'never a false zero', (tester) async {
    const node = DagNode(
      id: 'plan',
      label: 'Plan',
      kind: DagNodeKind.agent,
      state: DagNodeState.completed,
      invocationCount: 3,
      invocations: invocations,
    );

    await tester.pumpWidget(harness(node));

    expect(
      find.textContaining('— (not reported)'),
      findsOneWidget,
    );
  });

  testWidgets('a node with no ledger rows shows no Invocations section',
      (tester) async {
    const node = DagNode(
      id: 'plan',
      label: 'Plan',
      kind: DagNodeKind.agent,
      state: DagNodeState.idle,
    );

    await tester.pumpWidget(harness(node));

    expect(find.byKey(InspectorOverviewTab.invocationsSectionKey),
        findsNothing);
  });
}
