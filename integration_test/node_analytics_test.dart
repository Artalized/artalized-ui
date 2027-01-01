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

// REQ-UI-112 AC-002/AC-003/AC-004/AC-005: the offline demo service serves the
// node analytics views. The Stats tab shows the aggregates, the Trend tab marks
// both definition-hash changes, the Compare tab shows a delta for
// `demo-hash-a` vs `demo-hash-b` and the insufficient-sample reason (no delta)
// for the three-execution `demo-hash-c`.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _draft = 'demo:demo-pipeline/draft';

Future<void> _pumpHistory(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1400, 2400);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: NodeHistoryScreen(
        source: DemoPipelineMonitorApiService(),
        identity: _draft,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openTab(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(NodeHistoryScreen.tabKey(name)));
  await tester.pumpAndSettle();
}

Future<void> _compare(WidgetTester tester, String hashA, String hashB) async {
  await tester.enterText(
    find.byKey(NodeHistoryScreen.compareHashAKey),
    hashA,
  );
  await tester.enterText(
    find.byKey(NodeHistoryScreen.compareHashBKey),
    hashB,
  );
  await tester.tap(find.byKey(NodeHistoryScreen.compareButtonKey));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('node analytics Stats and Trend show metrics and both hash markers', (
    tester,
  ) async {
    await _pumpHistory(tester);

    await _openTab(tester, 'stats');
    expect(find.byKey(NodeHistoryScreen.nodeStatsKey), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(NodeHistoryScreen.statsMetricKey('Executions')))
          .data,
      '27',
    );

    await _openTab(tester, 'trend');
    expect(find.byKey(NodeHistoryScreen.nodeTrendKey), findsOneWidget);
    expect(
      find.byKey(NodeHistoryScreen.hashMarkerKey('demo-nr-13')),
      findsOneWidget,
    );
    expect(
      find.byKey(NodeHistoryScreen.hashMarkerKey('demo-nr-25')),
      findsOneWidget,
    );
    expect(
      find.byKey(NodeHistoryScreen.hashMarkerKey('demo-nr-14')),
      findsNothing,
    );
  });

  testWidgets('node analytics Compare shows a delta, then the insufficient-sample reason', (
    tester,
  ) async {
    await _pumpHistory(tester);
    await _openTab(tester, 'compare');

    await _compare(tester, 'demo-hash-a', 'demo-hash-b');
    expect(find.byKey(NodeHistoryScreen.compareTableKey), findsOneWidget);
    expect(find.text('Delta (B - A)'), findsOneWidget);
    expect(find.byKey(NodeHistoryScreen.compareReasonKey), findsNothing);

    await _compare(tester, 'demo-hash-a', 'demo-hash-c');
    expect(find.byKey(NodeHistoryScreen.compareReasonKey), findsOneWidget);
    expect(
      find.textContaining(
        'side B has 3 executions, below the minimum sample of 5',
      ),
      findsOneWidget,
    );
    expect(find.text('Delta (B - A)'), findsNothing);
  });
}
