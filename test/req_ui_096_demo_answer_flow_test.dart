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
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart';

// REQ-UI-096 AC8: the offline demo walks the one-action answer flow. The
// seeded reviewer gate on demo run #1 announces its wait in the run header;
// one Answer lands on the inspector composer with the release-narration
// draft, Send and Accept together, and Accept clears the wait.

const _demoRunId = 'demo-run-12345678';

Future<void> _settle(WidgetTester tester) async {
  // The demo fakes stream on timers; settle by bounded pumps rather than
  // pumpAndSettle, which never idles while the narration node streams.
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('desktop: Answer on the demo reviewer gate lands on the draft '
      'with Send and Accept, and Accept clears the wait', (tester) async {
    await setSurface(tester, const Size(1600, 1000));
    final service = DemoPipelineMonitorApiService();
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

    expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsOneWidget);
    await tester.tap(find.byKey(MonitorRunHeader.answerButtonKey));
    await _settle(tester);

    expect(replyInputHasFocus(tester), isTrue);
    expect(find.byKey(NodeThreadView.draftPanelKey), findsOneWidget);
    expect(find.byKey(NodeThreadView.sendButtonKey), findsOneWidget);
    expect(find.byKey(NodeThreadView.acceptButtonKey), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byKey(NodeThreadView.acceptButtonKey));
    await _settle(tester);

    expect(find.byKey(MonitorRunHeader.waitingForYouKey), findsNothing);
  });

  test('the demo Needs-you surfaces (sidebar, Runs page, palette, phone '
      'card) see the seeded reviewer gate', () async {
    final running = DemoRunningPipelinesApiService();
    addTearDown(running.dispose);
    final controller = RunningPipelinesController(api: running);
    addTearDown(controller.dispose);
    await controller.setProjects([
      const Project(
        id: 'demo-project',
        name: 'Demo Project',
        workspacePath: '/tmp/demo',
        createdAt: '2026-01-01T00:00:00Z',
        updatedAt: '2026-01-01T00:00:00Z',
        status: 'idle',
      ),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final waiting = controller.runningRuns
        .where((row) => row.hitlNeededNodes.isNotEmpty)
        .toList();
    expect(waiting, isNotEmpty,
        reason: 'the demo seeds a run waiting on its reviewer gate');
    expect(
      waiting.expand((row) => row.hitlNeededNodes).map((node) => node.shortId),
      contains('reviewer-gate'),
    );
  });

  test('the demo run lists the reviewer gate thread, so the '
      'All threads pane can show it read-only with an Answer link', () async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    final threads = await service.listChatThreads(_demoRunId);

    expect(threads.first.kind, 'global');
    expect(
      threads.where((t) => t.kind == 'node' && t.nodeId == 'reviewer-gate'),
      hasLength(1),
    );
  });
}
