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
import 'package:artalized_ui/src/screens/monitor/monitor_bottom_panel_panes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart';
import 'support/dag_views.dart';

// REQ-UI-096 AC7 reproductions, written before any fix: each case pins the
// geometry observed in the offscreen demo (1100 x 700 window, sidebar open,
// bottom panel expanded) rather than a hand-picked happy layout.

const _usage = NodeUsage(
  inputTokens: 1234567,
  outputTokens: 234567,
  reportedCost: 12.3456,
);

/// Asserts [inner] lies entirely inside [outer] (sub-pixel tolerance).
void _expectInside(Rect inner, Rect outer, String what) {
  const epsilon = 0.5;
  expect(
    inner.left >= outer.left - epsilon &&
        inner.top >= outer.top - epsilon &&
        inner.right <= outer.right + epsilon &&
        inner.bottom <= outer.bottom + epsilon,
    isTrue,
    reason: '$what $inner must lie inside $outer',
  );
}

Future<PipelineMonitorController> _controllerWithUsage() async {
  final service = FakeWaitingMonitorService(
    runs: [
      const PipelineRun(
        id: 'run-1',
        runNumber: 1,
        branch: 'main',
        status: 'running',
        startedAt: '2026-05-16T10:00:00Z',
        bindingProfile: 'mock',
      ),
    ],
  );
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'proj-1',
    pipelineId: 'pipe-1',
  );
  await controller.initialize();
  controller.runUsageTotal = _usage;
  return controller;
}

// The run header's real actions row at expanded width: Open in editor, Run
// test cases, the renderer toggle and the chat icon -- about 430 px wide.
const _actionsRow = SizedBox(width: 430, height: 40);

const _controlsRow = SizedBox(width: 160, height: 40);

Future<void> _pumpHeader(
  WidgetTester tester,
  PipelineMonitorController controller, {
  required double headerWidth,
}) async {
  await setSurface(tester, const Size(1100, 700));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: SizedBox(
            width: headerWidth,
            child: MonitorRunHeader(
              runs: controller.runs,
              selectedRun: controller.selectedRun,
              onChanged: (_) {},
              controller: controller,
              controlsSlot: _controlsRow,
              actionsSlot: _actionsRow,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('AC7: run cost chip', () {
    for (final width in const [534.0, 760.0, 1020.0]) {
      testWidgets('the whole cost chip and the Mock badge are visible in a '
          '${width.toInt()} px header', (tester) async {
        final controller = await _controllerWithUsage();
        addTearDown(controller.dispose);
        await _pumpHeader(tester, controller, headerWidth: width);

        final header = tester.getRect(find.byType(MonitorRunHeader));
        final chip = find.byKey(PipelineMonitorScreen.runUsageTotalKey);
        expect(chip, findsOneWidget);
        _expectInside(tester.getRect(chip), header, 'cost chip');
        expect(find.textContaining(r'$12.3456'), findsOneWidget);
        _expectInside(
          tester.getRect(find.byKey(PipelineMonitorScreen.bindingProfileBadgeKey)),
          header,
          'binding profile badge',
        );
      });
    }

    testWidgets('scrolling the actions strip never moves the cost chip out '
        'of the header', (tester) async {
      final controller = await _controllerWithUsage();
      addTearDown(controller.dispose);
      await _pumpHeader(tester, controller, headerWidth: 534);

      final header = tester.getRect(find.byType(MonitorRunHeader));
      final strips = tester.stateList<ScrollableState>(
        find.descendant(
          of: find.byType(MonitorRunHeader),
          matching: find.byType(Scrollable),
        ),
      );
      for (final strip in strips) {
        for (final edge in [
          strip.position.minScrollExtent,
          strip.position.maxScrollExtent,
        ]) {
          strip.position.jumpTo(edge);
          await tester.pumpAndSettle();
          _expectInside(
            tester.getRect(find.byKey(PipelineMonitorScreen.runUsageTotalKey)),
            header,
            'cost chip with the strip scrolled to $edge',
          );
        }
      }
    });
  });

  group('AC7: canvas minimap', () {
    Future<void> pumpCanvas(WidgetTester tester, Size pane) async {
      await setSurface(tester, const Size(1100, 700));
      await tester.pumpWidget(
        ChangeNotifierProvider<FeatureFlags>(
          create: (_) => FeatureFlags(),
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: pane.width,
                  height: pane.height,
                  child: const CanvasDagRenderer().render(
                    view: flatDagView(fixtureDag),
                    selectedNodeId: null,
                    onNodeTap: _noop,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final pane in const [Size(480, 100), Size(480, 140), Size(700, 400)]) {
      testWidgets('fits inside a ${pane.width.toInt()} x '
          '${pane.height.toInt()} canvas pane, clear of the zoom controls', (
        tester,
      ) async {
        await pumpCanvas(tester, pane);

        final paneRect = tester.getRect(find.byType(InteractiveViewer));
        final minimap = tester.getRect(find.byKey(CanvasDagRenderer.minimapKey));
        _expectInside(minimap, paneRect, 'minimap');

        final zoomControls = tester.getRect(
          find
              .ancestor(
                of: find.byKey(CanvasDagRenderer.fitToViewKey),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(minimap.overlaps(zoomControls), isFalse,
            reason: 'minimap $minimap overlaps zoom controls $zoomControls');
      });
    }

  });

  group('AC7: bottom-panel run log', () {
    testWidgets('the last run-log row scrolls fully into view inside the real '
        'bottom panel', (tester) async {
      await setSurface(tester, const Size(1100, 700));
      final nodes = [
        for (var i = 0; i < 40; i++)
          DagNode(
            id: 'n$i',
            label: 'Node $i',
            kind: DagNodeKind.script,
            state: DagNodeState.completed,
          ),
      ];
      final service = FakeWaitingMonitorService(
        dag: DagSnapshot(runId: 'run-1', nodes: nodes, edges: const []),
      );
      final controller = PipelineMonitorController(
        service: service,
        projectId: 'proj-1',
        pipelineId: 'pipe-1',
      );
      await controller.initialize();
      addTearDown(controller.dispose);
      final tabs = openFixtureTab();
      addTearDown(tabs.dispose);
      final panel = WorkbenchBottomPanelController();
      addTearDown(panel.dispose);
      panel.register(
        fixtureTabId,
        title: 'Run',
        panes: [
          WorkbenchBottomPanelPane(
            id: 'run-log',
            label: 'Run log',
            builder: (_) => RunLogPane(controller: controller),
          ),
        ],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WorkbenchPageController>.value(value: tabs),
            ChangeNotifierProvider<WorkbenchBottomPanelController>.value(
              value: panel,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const Expanded(child: SizedBox.expand()),
                  WorkbenchBottomPanel(
                    height: 220,
                    collapsed: false,
                    minHeight: 80,
                    maxHeight: 400,
                    onHeightChanged: (_) {},
                    onHeightCommitted: (_) {},
                    onCollapsedToggle: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final last = find.text('Node 39');
      await tester.scrollUntilVisible(
        last,
        200,
        scrollable: find.descendant(
          of: find.byKey(RunLogPane.listKey),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      final content = tester.getRect(find.byKey(WorkbenchBottomPanel.contentKey));
      final row = tester.getRect(
        find.ancestor(of: last, matching: find.byType(ListTile)),
      );
      _expectInside(row, content, 'last run-log row');
    });
  });
}

void _noop(String _) {}
