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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-067 AC-007: the sole widget test permitted for this requirement
// (`reference_suggestions_test.dart` covers the pure model; every behaviour
// on an audited real editor field belongs to the integration test). Exercises
// [ReferenceAutocompleteField] in isolation, standing in for a call site via
// a plain [TextField] wired through [fieldBuilder].

final _buildSuggestion = ReferenceSuggestion(
  kind: ReferenceKind.nodeOutput,
  nodeId: 'build',
  channel: 'output',
  nodeDisplayName: 'Build the artifact',
);
const _startSuggestion = ReferenceSuggestion(
  kind: ReferenceKind.nodeOutput,
  nodeId: 'start',
  channel: 'output',
);
const _variableSuggestion = ReferenceSuggestion(
  kind: ReferenceKind.pipelineVariable,
  variableName: 'release_tag',
);

List<ReferenceSuggestion> _fixtureSuggestions() =>
    [_buildSuggestion, _startSuggestion, _variableSuggestion];

class _Harness extends StatefulWidget {
  const _Harness({
    required this.controller,
    required this.focusNode,
    required this.mode,
    this.onReferenceInserted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ReferenceInsertionMode mode;
  final ValueChanged<ReferenceSuggestion>? onReferenceInserted;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: ReferenceAutocompleteField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            suggestions: _fixtureSuggestions(),
            mode: widget.mode,
            onReferenceInserted: widget.onReferenceInserted,
            fieldBuilder: (context, controller, focusNode) => TextField(
              key: const Key('hostField'),
              controller: controller,
              focusNode: focusNode,
              decoration: const InputDecoration(labelText: 'Field'),
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  late TextEditingController controller;
  late FocusNode focusNode;

  // Disposal is deliberately left to the harness's own StatefulWidget rather
  // than a global tearDown here: disposing a FocusNode while it still holds
  // focus schedules an async focus-manager update, and running that outside
  // the pump cycle of the test that owns it misattributes the resulting
  // error to whichever test happens to run next.
  setUp(() {
    controller = TextEditingController();
    focusNode = FocusNode();
  });

  Future<void> pumpHarness(
    WidgetTester tester, {
    ReferenceInsertionMode mode = ReferenceInsertionMode.wholeField,
    ValueChanged<ReferenceSuggestion>? onReferenceInserted,
  }) {
    return tester.pumpWidget(_Harness(
      controller: controller,
      focusNode: focusNode,
      mode: mode,
      onReferenceInserted: onReferenceInserted,
    ));
  }

  group('ReferenceAutocompleteField', () {
    testWidgets('overlay opens on focus with an empty field, listing every suggestion', (
      tester,
    ) async {
      await pumpHarness(tester);
      await tester.tap(find.byKey(const Key('hostField')));
      await tester.pumpAndSettle();

      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsOneWidget);
      expect(find.text(r'${nodes.build.output}'), findsOneWidget);
      expect(find.text(r'${nodes.start.output}'), findsOneWidget);
      expect(find.text(r'${pipeline.release_tag}'), findsOneWidget);
      // The friendly displayName renders as the secondary line when set,
      // falling back to the bare node id otherwise.
      expect(find.text('Build the artifact'), findsOneWidget);
      expect(find.text('start'), findsOneWidget);
    });

    testWidgets('filtering narrows case-insensitively on mixed-case input', (tester) async {
      await pumpHarness(tester);
      await tester.enterText(find.byKey(const Key('hostField')), 'BUI');
      await tester.pumpAndSettle();

      expect(find.text(r'${nodes.build.output}'), findsOneWidget);
      expect(find.text(r'${nodes.start.output}'), findsNothing);
      expect(find.text(r'${pipeline.release_tag}'), findsNothing);
    });

    testWidgets('wholeField mode: click selection writes the field-native bare form', (
      tester,
    ) async {
      ReferenceSuggestion? inserted;
      await pumpHarness(
        tester,
        onReferenceInserted: (s) => inserted = s,
      );
      await tester.tap(find.byKey(const Key('hostField')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ReferenceAutocompleteField.optionKey(r'${nodes.build.output}')));
      await tester.pumpAndSettle();

      expect(controller.text, 'build.output');
      expect(controller.selection, const TextSelection.collapsed(offset: 'build.output'.length));
      expect(inserted, _buildSuggestion);
      // Selecting closes the overlay.
      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsNothing);
    });

    testWidgets(
      'inlineToken mode: click selection replaces only the partial token, preserving prose',
      (tester) async {
        await pumpHarness(tester, mode: ReferenceInsertionMode.inlineToken);
        await tester.tap(find.byKey(const Key('hostField')));
        await tester.pumpAndSettle();
        // Set text/selection only after focusing (and thus after
        // RawAutocomplete's controller listener is attached), so this
        // assignment is what drives its options rebuild -- a tap here would
        // otherwise reposition the caret to the tap location and destroy the
        // mid-token selection this test depends on.
        controller.value = const TextEditingValue(
          text: r'Use ${nodes.bu for the release',
          selection: TextSelection.collapsed(offset: 14), // after "...nodes.bu"
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(ReferenceAutocompleteField.optionKey(r'${nodes.build.output}')),
        );
        await tester.pumpAndSettle();

        expect(controller.text, r'Use ${nodes.build.output} for the release');
        expect(
          controller.selection,
          // Right after the inserted token: 4 (leading "Use ") + the token's
          // own length.
          TextSelection.collapsed(offset: 4 + r'${nodes.build.output}'.length),
        );
      },
    );

    testWidgets(r'inlineToken mode: caret outside a ${...} token opens no overlay', (
      tester,
    ) async {
      await pumpHarness(tester, mode: ReferenceInsertionMode.inlineToken);
      await tester.enterText(find.byKey(const Key('hostField')), 'plain prose, no token here');
      await tester.pumpAndSettle();

      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsNothing);
    });

    testWidgets('arrow-down then Enter selects the highlighted option', (tester) async {
      await pumpHarness(tester);
      await tester.tap(find.byKey(const Key('hostField')));
      await tester.pumpAndSettle();
      // Unfiltered order is [build, start, variable]; arrow-down once moves
      // the highlight from build (index 0) to start (index 1).
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(controller.text, 'start.output');
      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsNothing);
    });

    testWidgets('Escape dismisses the overlay and leaves the typed text untouched', (
      tester,
    ) async {
      await pumpHarness(tester);
      await tester.enterText(find.byKey(const Key('hostField')), r'${nodes.b');
      await tester.pumpAndSettle();
      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsNothing);
      expect(controller.text, r'${nodes.b');
    });

    testWidgets(
      'free text that matches no suggestion survives focus loss unchanged',
      (tester) async {
        await pumpHarness(tester);
        await tester.enterText(find.byKey(const Key('hostField')), 'some/free-form value');
        await tester.pumpAndSettle();

        // Drop focus by moving it elsewhere.
        focusNode.unfocus();
        await tester.pumpAndSettle();

        expect(controller.text, 'some/free-form value');
        expect(find.byKey(ReferenceAutocompleteField.optionsListKey), findsNothing);
      },
    );
  });
}
