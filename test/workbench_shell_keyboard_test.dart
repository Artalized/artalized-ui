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

// REQ-UI-097 AC-006/AC-007/AC-009: shell-level keyboard dispatch against the
// real shell -- F6 region cycle, sidebar toggle, history, compact
// dispatch, and chrome heights following the text scaler.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/shell_keyboard_harness.dart';

// A run page whose body is the cheap "missing entity" fallback (no run id), on
// the harness pipeline so the check on the restored page keeps it.
WorkbenchPage _runPage(String name) => WorkbenchPage(
  id: 'runMonitor:$name',
  kind: WorkbenchPageKind.runMonitor,
  title: name,
  pipelineId: keyboardPipeline.id,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpShell(
    WidgetTester tester, {
    Size? size,
    double textScale = 1,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(tester.view.reset);
    tester.view.physicalSize = size ?? const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(shellHarness(textScale: textScale));
    await tester.pumpAndSettle();
  }

  WorkbenchPageController pageControllerOf(WidgetTester tester) =>
      Provider.of<WorkbenchPageController>(
        tester.element(find.byType(Scaffold).first),
        listen: false,
      );

  WorkbenchRegionFocus regionsOf(WidgetTester tester) =>
      Provider.of<WorkbenchRegionFocus>(
        tester.element(find.byType(Scaffold).first),
        listen: false,
      );

  Future<void> pressChord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool control = false,
    bool shift = false,
    bool alt = false,
  }) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(key);
    if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  // REQ-UI-097 AC-006
  testWidgets('F6 and Shift+F6 cycle focus between the shell regions and '
      'wrap', (tester) async {
    await pumpShell(tester);
    final regions = regionsOf(tester);

    expect(regions.focusedRegion, isNull);

    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.rail);

    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.sidebar);

    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.main);

    // The bottom panel is collapsed or absent on the Overview destination, so
    // the cycle wraps straight back to the rail.
    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.rail);

    await pressChord(tester, LogicalKeyboardKey.f6, shift: true);
    expect(regions.focusedRegion, WorkbenchRegion.main);
  });

  testWidgets('F6 skips a collapsed sidebar', (tester) async {
    await pumpShell(tester);
    final regions = regionsOf(tester);
    await pressChord(tester, LogicalKeyboardKey.keyB, control: true);
    expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);

    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.rail);

    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regions.focusedRegion, WorkbenchRegion.main);
  });

  // REQ-UI-097 AC-006
  testWidgets('Ctrl+B toggles the sidebar', (tester) async {
    await pumpShell(tester);
    expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);

    await pressChord(tester, LogicalKeyboardKey.keyB, control: true);
    expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsNothing);

    await pressChord(tester, LogicalKeyboardKey.keyB, control: true);
    expect(find.byKey(WorkbenchShell.sidebarSlotKey), findsOneWidget);
  });

  // REQ-UI-136
  testWidgets('Alt+Left and Alt+Right walk the pages visited, also after the '
      'page that held the focus closed', (tester) async {
    await pumpShell(tester);
    final pages = pageControllerOf(tester);
    await tester.tap(find.byKey(WorkbenchRail.runsKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(WorkbenchSidebar.runRowKey(keyboardRunningRun.id)),
    );
    await tester.pumpAndSettle();
    expect(pages.activePage?.runId, keyboardRunningRun.id);
    // Focus inside the run monitor goes away with it.
    await pressChord(tester, LogicalKeyboardKey.f6);
    await pressChord(tester, LogicalKeyboardKey.f6);
    await pressChord(tester, LogicalKeyboardKey.f6);
    expect(regionsOf(tester).focusedRegion, WorkbenchRegion.main);

    await pressChord(tester, LogicalKeyboardKey.arrowLeft, alt: true);
    expect(pages.activeDestination, WorkbenchDestination.runs);
    await pressChord(tester, LogicalKeyboardKey.arrowLeft, alt: true);
    expect(pages.activeDestination, WorkbenchDestination.overview);
    await pressChord(tester, LogicalKeyboardKey.arrowRight, alt: true);
    await pressChord(tester, LogicalKeyboardKey.arrowRight, alt: true);
    expect(pages.activePage?.runId, keyboardRunningRun.id);
    expect(find.byType(BackButton), findsNothing);
  });

  testWidgets('the mouse back and forward buttons walk the pages visited', (
    tester,
  ) async {
    await pumpShell(tester);
    final pages = pageControllerOf(tester);
    await tester.tap(find.byKey(WorkbenchRail.runsKey));
    await tester.pumpAndSettle();

    Future<void> click(int button) async {
      final gesture = await tester.startGesture(
        const Offset(900, 400),
        kind: PointerDeviceKind.mouse,
        buttons: button,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await click(kBackMouseButton);
    expect(pages.activeDestination, WorkbenchDestination.overview);
    await click(kForwardMouseButton);
    expect(pages.activeDestination, WorkbenchDestination.runs);
  });

  // REQ-UI-097 AC-007
  testWidgets('shell shortcuts dispatch in the compact shell', (tester) async {
    await pumpShell(tester, size: const Size(400, 800));
    expect(find.byType(CompactShell), findsOneWidget);
    final pageController = Provider.of<WorkbenchPageController>(
      tester.element(find.byType(CompactShell)),
      listen: false,
    );
    pageController.open(_runPage('run-a'));
    await tester.pumpAndSettle();

    await pressChord(tester, LogicalKeyboardKey.arrowLeft, alt: true);

    expect(pageController.activeDestination, WorkbenchDestination.overview);
  });

  // REQ-UI-097 AC-009
  testWidgets('chrome heights hold at the default text scale', (tester) async {
    await pumpShell(tester);
    pageControllerOf(tester).open(_runPage('run-a'));
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(WorkbenchShell.statusBarSlotKey)).height,
      24,
    );
  });

  testWidgets('the status bar grows with the text scaler', (
    tester,
  ) async {
    await pumpShell(tester, textScale: 1.5);
    pageControllerOf(tester).open(_runPage('run-a'));
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(WorkbenchShell.statusBarSlotKey)).height,
      24 * 1.5,
    );
  });

  // REQ-UI-097 AC-003
  testWidgets('the palette Launch entry opens the docked launch panel', (
    tester,
  ) async {
    // Wide enough for the pipelines toolbar beside the docked panel.
    await pumpShell(tester, size: const Size(2200, 1000));
    await tester.tap(find.byKey(WorkbenchRail.incidentsKey));
    await tester.pumpAndSettle();
    expect(find.byKey(LaunchPanel.panelKey), findsNothing);

    await pressChord(tester, LogicalKeyboardKey.keyK, control: true);
    tester.testTextInput.enterText('Launch');
    await tester.pumpAndSettle();
    await pressChord(tester, LogicalKeyboardKey.enter);

    expect(pageControllerOf(tester).activePage, isNull);
    expect(
      pageControllerOf(tester).activeDestination,
      WorkbenchDestination.overview,
    );
    expect(find.byKey(LaunchPanel.panelKey), findsOneWidget);
    expect(
      find.byType(Dialog),
      findsNothing,
      reason: 'no fullscreen launcher dialog',
    );
  });
}
