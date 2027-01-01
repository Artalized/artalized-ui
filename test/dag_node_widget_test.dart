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

Widget _harness(
  DagNode node, {
  bool recoveredByWatchdog = false,
  bool watchdogAttemptedRecovery = false,
  WatchdogNotAttempted? watchdogNotAttempted,
}) {
  return MaterialApp(
    home: Scaffold(
      body: DagNodeWidget(
        node: node,
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogAttemptedRecovery: watchdogAttemptedRecovery,
        watchdogNotAttempted: watchdogNotAttempted,
      ),
    ),
  );
}

void main() {
  // REQ-UI-033 AC-003: the orange-hand badge on `interactive: true` nodes is
  // gated purely by run state (`DagNode.requiresHitl`, i.e.
  // `state == DagNodeState.hitlNeeded`), independent of node kind. This
  // behavior predates REQ-UI-033 (see dag_node_widget.dart / dag_snapshot.dart)
  // — these tests give it explicit, node-kind-specific regression coverage
  // rather than relying on incidental coverage from other requirements.
  group('REQ-UI-033 AC-003: badge on interactive nodes during hitl_needed', () {
    testWidgets('interactive script node: badge shows at hitl_needed, '
        'clears once resolved', (tester) async {
      const pausedNode = DagNode(
        id: 'gather-input',
        label: 'Gather Input',
        kind: DagNodeKind.script,
        state: DagNodeState.hitlNeeded,
        interactive: true,
      );
      await tester.pumpWidget(_harness(pausedNode));
      expect(
        find.byKey(DagNodeWidget.hitlBadgeKey('gather-input')),
        findsOneWidget,
      );

      final resumedNode = pausedNode.copyWith(state: DagNodeState.running);
      await tester.pumpWidget(_harness(resumedNode));
      expect(
        find.byKey(DagNodeWidget.hitlBadgeKey('gather-input')),
        findsNothing,
      );
    });

    testWidgets('interactive agent node: badge shows at hitl_needed, '
        'clears once resolved', (tester) async {
      const pausedNode = DagNode(
        id: 'concierge',
        label: 'Concierge',
        kind: DagNodeKind.agent,
        state: DagNodeState.hitlNeeded,
        interactive: true,
      );
      await tester.pumpWidget(_harness(pausedNode));
      expect(
        find.byKey(DagNodeWidget.hitlBadgeKey('concierge')),
        findsOneWidget,
      );

      final completedNode = pausedNode.copyWith(state: DagNodeState.completed);
      await tester.pumpWidget(_harness(completedNode));
      expect(find.byKey(DagNodeWidget.hitlBadgeKey('concierge')), findsNothing);
    });

    testWidgets('badge presence is state-gated, not interactive-flag-gated: a '
        'non-interactive node at hitl_needed still shows it', (tester) async {
      const node = DagNode(
        id: 'legacy-gate',
        label: 'Legacy Gate',
        kind: DagNodeKind.hitl,
        state: DagNodeState.hitlNeeded,
      );
      await tester.pumpWidget(_harness(node));
      expect(
        find.byKey(DagNodeWidget.hitlBadgeKey('legacy-gate')),
        findsOneWidget,
        reason:
            'requiresHitl is derived purely from state, confirming AC-003 '
            'needs no additional gating for interactive: true nodes',
      );
    });

    testWidgets('an interactive node not currently paused shows no badge', (
      tester,
    ) async {
      const idleNode = DagNode(
        id: 'gather-input',
        label: 'Gather Input',
        kind: DagNodeKind.script,
        state: DagNodeState.idle,
        interactive: true,
      );
      await tester.pumpWidget(_harness(idleNode));
      expect(
        find.byKey(DagNodeWidget.hitlBadgeKey('gather-input')),
        findsNothing,
      );
    });
  });

  // REQ-UI-078 AC-001 / AC-003: the recovered / watchdog-attempted-recovery
  // corner badges are isolated presentation concerns of this reusable card
  // widget — driven purely by the two boolean flags, independent of the
  // DagNode's own state/kind — so unit coverage here is justified alongside
  // the full-monitor integration coverage for the underlying capability.
  group('REQ-UI-078: recovered / watchdog-attempted-recovery badges', () {
    const completedNode = DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    );
    const failedNode = DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.failed,
    );

    testWidgets('AC-001: a completed node with recoveredByWatchdog shows the '
        'recovered badge, not the watchdog-attempted badge', (tester) async {
      await tester.pumpWidget(
        _harness(completedNode, recoveredByWatchdog: true),
      );
      expect(
        find.byKey(DagNodeWidget.recoveredBadgeKey('deploy')),
        findsOneWidget,
      );
      expect(
        find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy')),
        findsNothing,
      );
    });

    testWidgets(
      'an ordinary completed node (no flags set) shows neither badge',
      (tester) async {
        await tester.pumpWidget(_harness(completedNode));
        expect(
          find.byKey(DagNodeWidget.recoveredBadgeKey('deploy')),
          findsNothing,
        );
        expect(
          find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AC-003: a failed node with watchdogAttemptedRecovery shows the '
      'watchdog-attempted badge, not the recovered badge',
      (tester) async {
        await tester.pumpWidget(
          _harness(failedNode, watchdogAttemptedRecovery: true),
        );
        expect(
          find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy')),
          findsOneWidget,
        );
        expect(
          find.byKey(DagNodeWidget.recoveredBadgeKey('deploy')),
          findsNothing,
        );
      },
    );

    testWidgets('an ordinary failed node (no flags set) shows neither badge', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(failedNode));
      expect(
        find.byKey(DagNodeWidget.recoveredBadgeKey('deploy')),
        findsNothing,
      );
      expect(
        find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy')),
        findsNothing,
      );
    });
  });

  // REQ-UI-090 option I: DagNodeWidget renders each kind's own colour
  // through the production app theme, as a 2px kind outline and a solid
  // kind chip whose glyph takes the card colour, in both brightnesses.
  group('REQ-UI-090: per-kind colours render through the app theme', () {
    const nodes = [
      DagNode(
        id: 'build',
        label: 'Build',
        kind: DagNodeKind.script,
        state: DagNodeState.idle,
      ),
      DagNode(
        id: 'approve',
        label: 'Approve',
        kind: DagNodeKind.hitl,
        state: DagNodeState.idle,
      ),
      DagNode(
        id: 'fan-out',
        label: 'Fan Out',
        kind: DagNodeKind.fanOut,
        state: DagNodeState.idle,
      ),
    ];

    for (final brightness in [Brightness.dark, Brightness.light]) {
      testWidgets('$brightness: chip and outline match NodeKindPalette', (
        tester,
      ) async {
        final tokens = brightness == Brightness.dark
            ? AppTokens.dark
            : AppTokens.light;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: brightness),
            home: Scaffold(
              body: Column(
                children: [for (final n in nodes) DagNodeWidget(node: n)],
              ),
            ),
          ),
        );

        final chipColours = <Color>{};
        for (final n in nodes) {
          final chip = tester.widget<Container>(
            find.byKey(NodeCardWidget.kindChipKey(n.id)),
          );
          final chipColour = (chip.decoration as BoxDecoration).color!;
          expect(chipColour, tokens.kind.forKind(n.kind));
          chipColours.add(chipColour);
          expect(
            tester
                .widget<Icon>(find.byKey(DagNodeWidget.kindIconKey(n.id)))
                .color,
            tokens.colors.card,
          );
          final card = tester.widget<NodeCardWidget>(
            find.ancestor(
              of: find.byKey(NodeCardWidget.kindChipKey(n.id)),
              matching: find.byType(NodeCardWidget),
            ),
          );
          expect(card.accentColor, tokens.kind.forKind(n.kind));
        }
        expect(chipColours.length, nodes.length);
      });
    }

    testWidgets('status never paints the outline: a failed node keeps its '
        'kind outline and shows status only via the badge', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.dark),
          home: const Scaffold(
            body: DagNodeWidget(
              node: DagNode(
                id: 'x',
                label: 'X',
                kind: DagNodeKind.agent,
                state: DagNodeState.failed,
              ),
            ),
          ),
        ),
      );
      final card = tester.widget<NodeCardWidget>(find.byType(NodeCardWidget));
      expect(card.accentColor, AppTokens.dark.kind.agent);
      expect(
        tester.widget<Icon>(find.byKey(DagNodeWidget.stateBadgeKey('x'))).color,
        AppTokens.dark.status.failed,
      );
    });
  });

  // The run-state badge and the watchdog badges are independent cues that a
  // recovered node carries at the same time, so they must not share a corner:
  // at equal offsets the watchdog icon paints on top of the state badge and
  // the node's state becomes unreadable exactly on the nodes that need it most.
  group('state badge and watchdog badge do not overlap', () {
    const recoveredNode = DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    );

    testWidgets('both are rendered and occupy disjoint rects', (tester) async {
      await tester.pumpWidget(
        _harness(recoveredNode, recoveredByWatchdog: true),
      );

      final stateBadge = find.byKey(DagNodeWidget.stateBadgeKey('deploy'));
      final recoveredBadge = find.byKey(
        DagNodeWidget.recoveredBadgeKey('deploy'),
      );
      expect(stateBadge, findsOneWidget);
      expect(recoveredBadge, findsOneWidget);
      expect(
        tester.getRect(stateBadge).overlaps(tester.getRect(recoveredBadge)),
        isFalse,
      );
    });

    testWidgets('the attempted-recovery badge is disjoint too', (tester) async {
      await tester.pumpWidget(
        _harness(
          recoveredNode.copyWith(state: DagNodeState.failed),
          watchdogAttemptedRecovery: true,
        ),
      );

      final stateBadge = find.byKey(DagNodeWidget.stateBadgeKey('deploy'));
      final attemptedBadge = find.byKey(
        DagNodeWidget.watchdogAttemptedBadgeKey('deploy'),
      );
      expect(stateBadge, findsOneWidget);
      expect(attemptedBadge, findsOneWidget);
      expect(
        tester.getRect(stateBadge).overlaps(tester.getRect(attemptedBadge)),
        isFalse,
      );
    });
  });

  // REQ-UI-115 AC-002: the not-attempted marker on a failed node's card.
  group('REQ-UI-115: watchdog not-attempted marker', () {
    const notAttempted = WatchdogNotAttempted(
      reason: WatchdogNotAttempted.reasonBudgetCap,
      summary: 'Agent Watchdog recovery not attempted: run budget cap reached.',
    );
    const failedNode = DagNode(
      id: 'deploy',
      label: 'Deploy',
      kind: DagNodeKind.script,
      state: DagNodeState.failed,
    );

    testWidgets('a failed node shows the marker naming the reason, disjoint '
        'from the state badge, and no attempted badge', (tester) async {
      await tester.pumpWidget(
        _harness(failedNode, watchdogNotAttempted: notAttempted),
      );

      final marker = find.byKey(
        DagNodeWidget.watchdogNotAttemptedMarkerKey('deploy'),
      );
      expect(marker, findsOneWidget);
      expect(
        find.descendant(
          of: marker,
          matching: find.text('Recovery not attempted: Budget cap'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(DagNodeWidget.watchdogAttemptedBadgeKey('deploy')),
        findsNothing,
      );
      expect(
        tester
            .getRect(find.byKey(DagNodeWidget.stateBadgeKey('deploy')))
            .overlaps(tester.getRect(marker)),
        isFalse,
      );
    });

    testWidgets(
      'a node that is not failed, or has no reason, shows no marker',
      (tester) async {
        await tester.pumpWidget(
          _harness(
            failedNode.copyWith(state: DagNodeState.completed),
            watchdogNotAttempted: notAttempted,
          ),
        );
        expect(
          find.byKey(DagNodeWidget.watchdogNotAttemptedMarkerKey('deploy')),
          findsNothing,
        );

        await tester.pumpWidget(_harness(failedNode));
        expect(
          find.byKey(DagNodeWidget.watchdogNotAttemptedMarkerKey('deploy')),
          findsNothing,
        );
      },
    );
  });

  // REQ-PIPELINE-082 AC-004: "xN" invocation-count badge beside the usage
  // caption.
  group('invocation-count badge', () {
    const node = DagNode(
      id: 'plan',
      label: 'Plan',
      kind: DagNodeKind.agent,
      state: DagNodeState.completed,
      usage: NodeUsage(inputTokens: 100, outputTokens: 50),
    );

    testWidgets('a node with more than one invocation shows the "xN" badge', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(node.copyWith(invocationCount: 3)));

      expect(
        find.byKey(DagNodeWidget.invocationBadgeKey('plan')),
        findsOneWidget,
      );
      expect(find.text('x3'), findsOneWidget);
    });

    testWidgets('a node with exactly one invocation shows no badge', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(node.copyWith(invocationCount: 1)));

      expect(
        find.byKey(DagNodeWidget.invocationBadgeKey('plan')),
        findsNothing,
      );
    });

    testWidgets('a node with no invocation count reported shows no badge', (
      tester,
    ) async {
      await tester.pumpWidget(_harness(node));

      expect(
        find.byKey(DagNodeWidget.invocationBadgeKey('plan')),
        findsNothing,
      );
    });
  });
}
