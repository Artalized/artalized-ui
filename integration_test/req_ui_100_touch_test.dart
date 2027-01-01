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

// REQ-UI-100 task-06: touch-safe tooltips and no keyboard-shortcut hints at
// compact width (TC-007).

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/tooltips/app_tooltips.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _project = Project(
  id: 'proj-100-touch',
  name: 'Touch Project',
  workspacePath: '/tmp/touch-100',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipeline = Pipeline(
  id: 'pipe-100-touch',
  pipelineConfig: '.artalized/pipelines/touch.yaml',
  status: 'registered',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpAt(WidgetTester tester, Size size) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(initialProjects: const [_project]),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipeline],
      ),
      pipelineOverviewApiServiceFactory: () =>
          FakePipelineOverviewApiService(initialPipelines: const [_pipeline]),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
  await waitForWorkbench(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('REQ-UI-100 AC-007: touch tooltips and key hints', () {
    testWidgets('a touch long-press shows a tooltip that does not stick', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(360, 800));
      const message = 'Touch tooltip probe';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          home: const Scaffold(
            body: Center(
              child: Tooltip(
                message: message,
                child: SizedBox(width: 120, height: 48, child: Text('probe')),
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('probe')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(message), findsOneWidget);
      await gesture.up();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text(message), findsNothing);
    });

    testWidgets('at 360 px no rendered tooltip text carries a key hint', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(360, 800));
      expect(AppTooltips.showKeyHints, isFalse);
      expect(find.textContaining('Ctrl'), findsNothing);
      expect(find.textContaining('Shift+'), findsNothing);
      for (final message in [
        AppTooltips.editor.undo,
        AppTooltips.editor.save,
        AppTooltips.canvas.zoomIn,
        AppTooltips.canvas.fitToView,
        AppTooltips.monitor.editPipeline,
      ]) {
        expect(message, isNot(contains('Ctrl')));
        expect(message, isNot(contains('Shift+')));
        expect(message, isNot(contains('F5')));
        expect(message, isNot(contains('(')));
      }
    });

    testWidgets('at 1440 px the tooltips still carry the shortcut', (
      tester,
    ) async {
      await _pumpAt(tester, const Size(1440, 900));
      expect(AppTooltips.showKeyHints, isTrue);
      expect(AppTooltips.canvas.zoomIn, 'Zoom in (Ctrl++)');
      expect(AppTooltips.editor.undo, contains('Ctrl/Cmd+Z'));
    });
  });
}
