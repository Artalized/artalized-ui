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
import 'package:artalized_ui/src/screens/monitor/monitor_cockpit_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-125 AC-005: the offline demo fakes walk the monitor inspector's
// resize, collapse and full-width canvas. The seeded running run (demo run
// #1) is opened on `DemoPipelineMonitorApiService`; the steps mirror the
// REQ-UI-125 section of doc/demo.md.

const _demoRunId = 'demo-run-12345678';

Future<void> _settle(WidgetTester tester) async {
  // The demo fakes stream on timers; settle by bounded pumps rather than
  // pumpAndSettle, which never idles while the narration node streams.
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

double _bodyWidth(WidgetTester tester) =>
    tester.getRect(find.byType(MonitorCockpitBody)).width;

double _dagWidth(WidgetTester tester) =>
    tester.getRect(find.byKey(PipelineMonitorScreen.dagOverviewViewKey)).width;

double _inspectorWidth(WidgetTester tester) =>
    tester.getRect(find.byKey(MonitorCockpitBody.inspectorDockKey)).width;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('desktop: the demo run walks the full-width canvas, the resize '
      'and the collapse', (tester) async {
    await setSurface(tester, const Size(1600, 1000));
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: fixtureProject,
            pipeline: fixturePipeline,
            initialRunId: _demoRunId,
            monitorService: service,
          ),
        ),
      ),
    );
    await _settle(tester);

    // Full-width canvas with no selection: no placeholder inspector.
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);
    expect(find.byKey(MonitorCockpitBody.inspectorDividerKey), findsNothing);
    expect(_dagWidth(tester), closeTo(_bodyWidth(tester), 1));

    // Selecting a node opens the inspector at one third of the body.
    await tester.tap(find.byKey(DagNodeWidget.nodeKey('concierge')));
    await _settle(tester);
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
    expect(_inspectorWidth(tester), closeTo(_bodyWidth(tester) / 3, 1));

    // Resize with the drag handle.
    final before = _inspectorWidth(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(MonitorCockpitBody.inspectorSplitterKey)),
    );
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    await gesture.up();
    await _settle(tester);
    expect(_inspectorWidth(tester), greaterThan(before + 60));

    // Collapse to the edge bar, node still selected; the bar re-expands.
    await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
    await _settle(tester);
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);
    expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsOneWidget);
    expect(_dagWidth(tester), closeTo(_bodyWidth(tester) - 28, 1));

    await tester.tap(find.byKey(MonitorCockpitBody.inspectorExpandKey));
    await _settle(tester);
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
  });

  testWidgets('desktop: Answer on the seeded reviewer gate re-expands a '
      'collapsed inspector', (tester) async {
    await setSurface(tester, const Size(1600, 1000));
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MultiProvider(
          providers: [
            ChangeNotifierProvider<FeatureFlags>(create: (_) => FeatureFlags()),
            ChangeNotifierProvider<AuthController>(
              create: (_) => AuthController(FakeAuthClient()),
            ),
          ],
          child: PipelineMonitorScreen(
            project: fixtureProject,
            pipeline: fixturePipeline,
            initialRunId: _demoRunId,
            monitorService: service,
          ),
        ),
      ),
    );
    await _settle(tester);

    await tester.tap(find.byKey(DagNodeWidget.nodeKey('concierge')));
    await _settle(tester);
    await tester.tap(find.byKey(MonitorCockpitBody.inspectorCollapseKey));
    await _settle(tester);
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsNothing);

    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await _settle(tester);

    expect(find.byKey(MonitorCockpitBody.inspectorExpandKey), findsNothing);
    expect(find.byKey(PipelineMonitorScreen.nodeDetailViewKey), findsOneWidget);
  });
}
