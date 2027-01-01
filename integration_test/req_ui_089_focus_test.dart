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

// REQ-UI-089 task-10: integration coverage for AC-005 on the real shell.
// `app_theme_test.dart` already asserts the token/ButtonStyle resolution
// half (both brightnesses define non-transparent hover/focus/focus-ring
// tokens, and every button theme resolves them); this file asserts the
// half that unit test cannot: the shell's own hand-rolled clickables (the
// breadcrumb, the bottom-panel collapse toggle) are genuinely part of the
// keyboard focus traversal -- the concrete failure mode the AC's rationale
// names is a `GestureDetector`, which is invisible to `Tab` traversal
// entirely, unlike the `InkWell`/`Material` these sites already use.

import 'dart:ui' show PointerDeviceKind;

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_incidents_api_service.dart';
import 'helpers/fake_packs_api_service.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_pipeline_editor_api_service.dart';
import 'helpers/fake_pipeline_monitor_api_service.dart';
import 'helpers/fake_pipeline_overview_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';
import 'helpers/fake_secure_session_store.dart';
import 'helpers/mock_server.dart';
import 'helpers/shell_navigation.dart';

const _projectAlpha = Project(
  id: 'proj-alpha',
  name: 'Alpha Project',
  workspacePath: '/tmp/alpha',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

const _pipelineAlpha = Pipeline(
  id: 'pipe-alpha',
  pipelineConfig: '.artalized/pipelines/alpha.yaml',
  status: 'registered',
);

MockResponse _okHealth(MockRequest _) =>
    const MockResponse(body: '{"status":"ok"}');

Future<void> _pumpApp(WidgetTester tester) async {
  final server = await MockServer.start();
  server.respondTo('/health', _okHealth);
  addTearDown(server.stop);

  await tester.pumpWidget(
    ArtalizedApp(
      authClient: FakeAuthClient(),
      sessionStore: FakeSecureSessionStore(),
      initialServerUrl: server.url,
      connectionPollInterval: const Duration(milliseconds: 200),
      connectionRequestTimeout: const Duration(seconds: 1),
      projectApiService: FakeProjectApiService(
        initialProjects: const [_projectAlpha],
      ),
      pipelineApiService: FakePipelineApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      pipelineOverviewApiServiceFactory: () => FakePipelineOverviewApiService(
        initialPipelines: const [_pipelineAlpha],
      ),
      runningPipelinesApiServiceFactory: () => FakeRunningPipelinesApiService(
        pipelinesByProject: const {
          'proj-alpha': [_pipelineAlpha],
        },
      ),
      incidentsApiServiceFactory: () => FakeIncidentsApiService(),
      packsApiServiceFactory: () => FakePacksApiService(),
      editorApiService: FakePipelineEditorApiService(
        yamlByPipelineConfig: {_pipelineAlpha.pipelineConfig: 'nodes: []'},
      ),
      monitorServiceFactory: (_, _) => FakePipelineMonitorApiService(),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await tester.pumpAndSettle();
}

/// Sends `Tab` up to [maxPresses] times, returning `true` the first time the
/// primary focus lands inside [target] -- proving [target] is reachable by
/// keyboard traversal at all, which a `GestureDetector` never would be.
///
/// `FocusNode.context` is the element of the `Focus`/`FocusScope` widget
/// that created the node -- for an `InkWell` that is an internal widget
/// built a level BELOW the keyed widget itself, not the keyed element in
/// [target], so the comparison matches against any `Focus` descendant of
/// [target] as well as [target] itself.
Future<bool> _tabUntilFocused(
  WidgetTester tester,
  Finder target, {
  int maxPresses = 60,
}) async {
  final focusDescendants = find.descendant(
    of: target,
    matching: find.byType(Focus),
    matchRoot: true,
  );
  for (var i = 0; i < maxPresses; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    if (focusedContext == null) continue;
    if (target.evaluate().contains(focusedContext)) return true;
    if (focusDescendants.evaluate().contains(focusedContext)) return true;
  }
  return false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'the bottom-panel collapse toggle is reachable by Tab traversal and '
    'activates on Enter',
    (tester) async {
      await _pumpApp(tester);
      await openProjectInShell(tester);
      // REQ-UI-099 AC-006: the bottom panel renders nothing on a tab with
      // no content, so open the editor tab, which contributes content.
      await openPipelineEditor(tester, 'pipe-alpha');

      // Registering content auto-expands the panel, so the collapse toggle
      // is the one on screen.
      final toggleFinder = find.byKey(WorkbenchBottomPanel.collapseToggleKey);
      expect(toggleFinder, findsOneWidget);

      final reached = await _tabUntilFocused(tester, toggleFinder);
      expect(
        reached,
        isTrue,
        reason:
            'the bottom-panel toggle must be part of keyboard Tab '
            'traversal (AC-005) -- a GestureDetector would never be',
      );

      // Keyboard-activate the focused toggle -- InkWell/ButtonStyleButton
      // wire Enter/Space to the same onTap a pointer would trigger.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(WorkbenchBottomPanel.collapseToggleKey), findsNothing);
      expect(find.byKey(WorkbenchBottomPanel.expandToggleKey), findsOneWidget);
    },
  );

  testWidgets(
    'a breadcrumb link is reachable by Tab traversal and Enter follows it',
    (tester) async {
      await _pumpApp(tester);
      await openProjectInShell(tester);
      await openPipelineEditor(tester, _pipelineAlpha.id);

      final crumb = find.byKey(WorkbenchBreadcrumbs.projectCrumbKey);
      final reached = await _tabUntilFocused(tester, crumb);
      expect(reached, isTrue, reason: 'the way back must be reachable (AC-005)');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        pagesOf(tester).activeDestination,
        WorkbenchDestination.overview,
      );
    },
  );

  testWidgets(
    'hovering a Pipelines table row with a mouse pointer does not throw '
    'and the row stays hit-testable (hover overlay path exercised)',
    (tester) async {
      await _pumpApp(tester);
      await openProjectInShell(tester);

      final rowFinder = find.byKey(const ValueKey('available-pipe-alpha'));
      expect(rowFinder, findsOneWidget);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();
      await gesture.moveTo(tester.getCenter(rowFinder));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(rowFinder, findsOneWidget);
    },
  );
}
