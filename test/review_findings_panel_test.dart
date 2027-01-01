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

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:artalized_ui/src/editor/review_findings_panel.dart';
import 'package:artalized_ui/src/models/review_report.dart';

Widget _wrap(Widget child) =>
    MaterialApp(home: Scaffold(body: SizedBox(width: 1400, height: 400, child: child)));

const _reportWithNodeFinding = ReviewReport(
  rootPipeline: 'demo',
  pipelinesVisited: ['demo'],
  findings: [
    ReviewFinding(
      severity: ReviewSeverity.warning,
      category: 'model_hint',
      message: 'Consider pinning a model',
      path: 'nodes.build',
      nodeId: 'build',
    ),
    ReviewFinding(
      severity: ReviewSeverity.info,
      category: 'pipeline_meta',
      message: 'Pipeline has no description',
      path: 'pipeline',
    ),
  ],
  fatalCount: 0,
  warningCount: 1,
  infoCount: 1,
);

void main() {
  group('ReviewFindingsPanel (REQ-UI-084 AC-003)', () {
    testWidgets('renders no-findings state with no report', (tester) async {
      await tester.pumpWidget(_wrap(const ReviewFindingsPanel(
        report: null,
        inFlight: false,
      )));

      expect(find.byKey(ReviewFindingsPanel.panelKey), findsOneWidget);
      expect(find.byKey(ReviewFindingsPanel.noFindingsKey), findsNothing);
      expect(find.byKey(ReviewFindingsPanel.inFlightKey), findsNothing);
    });

    testWidgets('renders the in-flight indicator while a review is running',
        (tester) async {
      await tester.pumpWidget(_wrap(const ReviewFindingsPanel(
        report: null,
        inFlight: true,
      )));

      expect(find.byKey(ReviewFindingsPanel.inFlightKey), findsOneWidget);
    });

    testWidgets('renders one row per finding with a jump-to-node action',
        (tester) async {
      await tester.pumpWidget(_wrap(const ReviewFindingsPanel(
        report: _reportWithNodeFinding,
        inFlight: false,
      )));

      expect(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)), findsOneWidget);
      expect(find.byKey(ReviewFindingsPanel.jumpToNodeKey(1)), findsOneWidget);
    });

    testWidgets('jump-to-node is disabled for a finding with no node id',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_wrap(const ReviewFindingsPanel(
        report: _reportWithNodeFinding,
        inFlight: false,
      )));

      // Findings sort fatal -> warning -> info, so index 1 is the node-less
      // info finding. jumpToNodeKey is the TextButton's own key.
      final button =
          tester.widget<TextButton>(find.byKey(ReviewFindingsPanel.jumpToNodeKey(1)));
      expect(button.onPressed, isNull);
    });

    testWidgets('tapping jump-to-node invokes the callback with the finding',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      ReviewFinding? jumped;
      await tester.pumpWidget(_wrap(ReviewFindingsPanel(
        report: _reportWithNodeFinding,
        inFlight: false,
        onJumpToNode: (finding) => jumped = finding,
      )));

      await tester.tap(find.byKey(ReviewFindingsPanel.jumpToNodeKey(0)));
      await tester.pump();

      expect(jumped?.nodeId, 'build');
    });
  });
}
