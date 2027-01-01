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

// REQ-UI-097 AC-011: drives the keyboard-only supervision path through the
// real app against the offline demo fakes -- the command palette to a waiting
// item, the reply typed and sent from the keyboard, the F6 region cycle and
// the activation of a canvas node with Enter -- never touching the pointer
// once the shell is up.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/canvas_node_focus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

const _waitingNodeLabel = 'Reviewer gate';

// The default demo activity cadence, not a faster one: with a short cadence
// every ticker event schedules a frame and `pumpAndSettle` never settles on a
// slow software-rendered display.
Widget _demoApp() =>
    buildDemoApp();

Future<void> _loginAndOpenDemoProject(WidgetTester tester) async {
  await tester.pumpWidget(_demoApp());
  await pumpUntil(
    tester,
    () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
    description: 'demo login screen',
  );
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await waitForWorkbench(tester);
  await switchProjectFromSidebar(tester, 'demo-project');
}

// The demo's activity loop keeps frames coming, so `pumpAndSettle` never
// settles once a run is open: pump a fixed few frames instead.
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 3; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool control = false,
  bool shift = false,
  bool settle = true,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (settle) await _settle(tester);
}

WorkbenchRegionFocus _regions(WidgetTester tester) =>
    Provider.of<WorkbenchRegionFocus>(
      tester.element(find.byType(WorkbenchPageHost)),
      listen: false,
    );

// The node id of the canvas node holding primary focus, if any.
String? _focusedCanvasNodeId() {
  final focusContext = FocusManager.instance.primaryFocus?.context;
  if (focusContext == null) return null;
  String? nodeId;
  focusContext.visitAncestorElements((ancestor) {
    final key = ancestor.widget.key;
    if (key is ValueKey<String> && key.value.startsWith('dag-node-')) {
      nodeId = key.value.substring('dag-node-'.length);
      return false;
    }
    return true;
  });
  return nodeId;
}

bool _replyInputHasFocus(WidgetTester tester) {
  final editable = find.descendant(
    of: find.byKey(NodeThreadView.inputFieldKey),
    matching: find.byType(EditableText),
  );
  if (editable.evaluate().isEmpty) return false;
  return tester.widget<EditableText>(editable).focusNode.hasFocus;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets(
    'TC-011: palette to a waiting item, reply, F6 region cycle and canvas '
    'node activation, all from the keyboard -- AC-011',
    (tester) async {
      await _loginAndOpenDemoProject(tester);
      debugPrint('TC-011: demo project open');
      await pumpUntil(
        tester,
        () => find
            .byKey(
              WorkbenchSidebar.needsYouRowKey(
                'demo-run-12345678',
                _waitingNodeLabel,
              ),
            )
            .evaluate()
            .isNotEmpty,
        description: 'the seeded run is waiting for the user',
      );

      // 1. The palette lists the waiting item first with an empty query, and
      // Enter opens it answer-focused.
      await _press(tester, LogicalKeyboardKey.keyK, control: true);
      final firstRow = tester.widgetList<ListTile>(find.byType(ListTile)).first;
      expect(
        (firstRow.key! as ValueKey<String>).value,
        startsWith('command-palette-row-needs-you:'),
      );
      await _press(tester, LogicalKeyboardKey.enter);
      debugPrint('TC-011: palette entry chosen');

      // 2. The reply input holds focus; the reply is typed and sent.
      await pumpUntil(
        tester,
        () => _replyInputHasFocus(tester),
        timeout: const Duration(seconds: 60),
        description: 'the reply input holds keyboard focus',
      );
      tester.testTextInput.enterText('Ship it as written');
      await tester.pump();
      await _press(tester, LogicalKeyboardKey.enter, control: true);
      await pumpUntil(
        tester,
        () => find.textContaining('Ship it as written').evaluate().isNotEmpty,
        timeout: const Duration(seconds: 60),
        description: 'the sent reply in the thread',
      );

      debugPrint('TC-011: reply sent');
      // 3. F6 cycles between regions and wraps; Shift+F6 goes back.
      final regions = _regions(tester);
      final visited = <WorkbenchRegion?>[regions.focusedRegion];
      for (var step = 0; step < 6; step++) {
        await _press(tester, LogicalKeyboardKey.f6);
        visited.add(regions.focusedRegion);
      }
      expect(
        visited.whereType<WorkbenchRegion>().toSet().length,
        greaterThan(2),
      );
      final before = regions.focusedRegion;
      await _press(tester, LogicalKeyboardKey.f6);
      await _press(tester, LogicalKeyboardKey.f6, shift: true);
      expect(regions.focusedRegion, before);

      debugPrint('TC-011: F6 cycle checked');
      // 4. Tab reaches a canvas node and Enter selects it like a tap.
      var guard = 0;
      while (_focusedCanvasNodeId() == null && guard++ < 120) {
        await _press(tester, LogicalKeyboardKey.tab, settle: false);
      }
      final focusedNodeId = _focusedCanvasNodeId();
      expect(focusedNodeId, isNotNull, reason: 'Tab reaches a canvas node');
      await _press(tester, LogicalKeyboardKey.enter);
      final node = find.descendant(
        of: find.byKey(DagNodeWidget.nodeKey(focusedNodeId!)),
        matching: find.byType(CanvasNodeFocusable),
      );
      expect(tester.widget<CanvasNodeFocusable>(node).selected, isTrue);
    },
  );
}
