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

import 'package:artalized_ui/artalized_ui.dart' show AuthController, ServerConfig;
import 'package:artalized_ui/src/connection/connection_controller.dart';
import 'package:artalized_ui/src/shell/compact/compact_runs_view.dart';
import 'package:artalized_ui/src/shell/workbench_runs_document.dart';
import 'package:artalized_ui/src/shell/workbench_sidebar.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shortcuts/command_palette_entries.dart';
import 'package:artalized_ui/src/theme/theme_mode_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/req_ui_096_fakes.dart' show FakeAuthClient;
import 'support/req_ui_096_shell_fakes.dart';

// REQ-UI-096 AC3: every Needs-you entry point opens the waiting run's tab
// with a pending answer for the waiting node (consumed by the monitor, see
// req_ui_096_needs_you_landing_test.dart); entry points for runs that are
// not waiting never leave one.

final _waitingTabId = WorkbenchPage.idFor(
  kind: WorkbenchPageKind.runMonitor,
  runId: seededWaitingRunId,
);
final _plainTabId = WorkbenchPage.idFor(
  kind: WorkbenchPageKind.runMonitor,
  runId: seededPlainRunId,
);

void _expectAnswerRequested(SeededShell shell) {
  expect(shell.tabs.activePage?.id, _waitingTabId);
  expect(shell.tabs.consumeAnswer(_waitingTabId), seededWaitingNodeId);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('sidebar Needs-you row', (tester) async {
    final shell = await seedShell(tester);
    await tester.pumpWidget(
      shell.wrap(const SizedBox(width: 300, child: WorkbenchSidebar())),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(
        WorkbenchSidebar.needsYouRowKey(seededWaitingRunId, seededWaitingNodeName),
      ),
    );
    await tester.pumpAndSettle();
    _expectAnswerRequested(shell);

    await tester.tap(find.byKey(WorkbenchSidebar.runRowKey(seededPlainRunId)));
    await tester.pumpAndSettle();
    expect(shell.tabs.activePage?.id, _plainTabId);
    expect(shell.tabs.consumeAnswer(_plainTabId), isNull);
  });

  testWidgets('Runs page (the start page Needs-you list) row of a waiting run', (
    tester,
  ) async {
    final shell = await seedShell(tester);
    await tester.pumpWidget(shell.wrap(const WorkbenchRunsDocument()));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(WorkbenchRunsDocument.statusFilterKey(RunsStatusFilter.needsYou.name)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(WorkbenchRunsDocument.rowKey(seededWaitingRunId)));
    await tester.pumpAndSettle();
    _expectAnswerRequested(shell);
  });

  testWidgets('command palette Needs-you entry', (tester) async {
    final shell = await seedShell(tester);
    final themeMode = ThemeModeController();
    final entries = buildPaletteEntries(
      projects: const [shellProject],
      pageController: shell.tabs,
      overview: shell.overview,
      runningPipelines: shell.running,
      incidents: shell.incidents,
      themeMode: themeMode,
      connectionController: ConnectionController(
        serverConfig: ServerConfig(initialUrl: 'http://localhost:8765'),
        authController: AuthController(FakeAuthClient()),
      ),
    );

    final needsYou = entries.where((e) => e.category == 'Needs you').toList();
    expect(needsYou, hasLength(1));
    expect(needsYou.single.title, contains(seededWaitingNodeName));

    needsYou.single.execute();
    _expectAnswerRequested(shell);
  });

  testWidgets('phone Needs-you card Open', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final shell = await seedShell(tester);
    await tester.pumpWidget(shell.wrap(const CompactRunsView()));
    await tester.pumpAndSettle();

    final card = find.byKey(
      CompactRunsView.needsYouRowKey(seededWaitingRunId, seededWaitingNodeId),
    );
    await tester.tap(
      find.descendant(
        of: card,
        matching: find.byKey(CompactRunsView.openKey(seededWaitingRunId)),
      ),
    );
    await tester.pumpAndSettle();
    _expectAnswerRequested(shell);
  });
}
