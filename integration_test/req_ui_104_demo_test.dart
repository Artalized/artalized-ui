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

// REQ-UI-104 demo surface: the offline demo build (`buildDemoApp()`) raises
// the schema error on a refused save and its scripted helper proposes, applies
// and re-checks -- once resolving the error, once leaving it in place.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/editor/fix_helper_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/pump_helpers.dart';
import 'helpers/shell_navigation.dart';

Future<void> _openDemoEditor(WidgetTester tester, String pipelineId) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(buildDemoApp());
  await pumpUntil(
    tester,
    () => find.byKey(LoginScreen.loginButtonKey).evaluate().isNotEmpty,
    description: 'demo login screen',
  );
  await tester.tap(find.byKey(LoginScreen.loginButtonKey));
  await pumpUntil(
    tester,
    () => find.byType(WorkbenchSidebar).evaluate().isNotEmpty,
    description: 'Demo Project workbench',
  );
  await openRailDestination(tester, WorkbenchRail.overviewKey);
  final row = find.byKey(ValueKey('available-$pipelineId'));
  await pumpUntil(
    tester,
    () => find
        .byKey(ProjectOverviewTab.availableListKey)
        .evaluate()
        .isNotEmpty,
    description: 'the available-pipelines list',
  );
  // The table is lazy and the demo catalog long: scroll the row into build.
  if (row.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(ProjectOverviewTab.availableListKey),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 200,
    );
  }
  await tester.ensureVisible(row);
  await tester.pump();
  await tester.tap(row);
  await pumpUntil(
    tester,
    () => find.byKey(PipelineEditorScreen.canvasViewKey).evaluate().isNotEmpty,
    description: 'editor loaded',
    timeout: const Duration(seconds: 10),
  );
}

Future<void> _saveAndAskHelper(WidgetTester tester) async {
  await tester.tap(find.byKey(PipelineEditorScreen.saveButtonKey));
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineEditorScreen.askHelperSchemaKey)
        .evaluate()
        .isNotEmpty,
    description: 'schema error banner with the helper action',
  );
  await tester.tap(find.byKey(PipelineEditorScreen.askHelperSchemaKey));
  await pumpUntil(
    tester,
    () => find.byKey(FixHelperPanel.diffKey).evaluate().isNotEmpty,
    description: 'proposal diff',
  );
}

bool _outcomeContains(String text) => find
    .byWidgetPredicate((widget) =>
        widget.key == FixHelperPanel.outcomeKey &&
        widget is Text &&
        (widget.data ?? '').contains(text))
    .evaluate()
    .isNotEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'the schema example is refused on save, proposed, approved and resolved',
    (tester) async {
      await _openDemoEditor(tester, 'demo-fix-helper-schema-example');
      await _saveAndAskHelper(tester);

      expect(find.text('Field: pipeline.variables.tags'), findsOneWidget);
      await tester.tap(find.byKey(FixHelperPanel.approveKey));
      await pumpUntil(
        tester,
        () => _outcomeContains('Resolved'),
        description: 'resolved outcome',
        timeout: const Duration(seconds: 10),
      );
    },
  );

  testWidgets(
    'the non-clearing example applies but is reported as still failing',
    (tester) async {
      await _openDemoEditor(tester, 'demo-fix-helper-nonclearing-example');
      await _saveAndAskHelper(tester);

      await tester.tap(find.byKey(FixHelperPanel.approveKey));
      await pumpUntil(
        tester,
        () => _outcomeContains('still reported'),
        description: 'still-reported outcome',
        timeout: const Duration(seconds: 10),
      );
      expect(_outcomeContains('Resolved'), isFalse);
    },
  );
}
