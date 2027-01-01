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

Widget _hostWith({
  required ScriptOutputs? outputs,
  required ValueChanged<ScriptOutputs?> onChanged,
  Set<String> referencedOutputs = const <String>{},
  String nodeId = 'test-node',
}) {
  return MaterialApp(
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(8),
        child: OutputsSection(
          nodeId: nodeId,
          outputs: outputs,
          referencedOutputs: referencedOutputs,
          onChanged: onChanged,
        ),
      ),
    ),
  );
}

void main() {
  group('OutputsSection', () {
    testWidgets(
      'AC-001: collapsed by default — Configure outputs entry-point button shown',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: null,
          onChanged: (_) {},
        ));
        expect(find.byKey(OutputsSection.enableButtonKey), findsOneWidget);
        // The full editor surface is not visible until enabled.
        expect(find.byKey(OutputsSection.modeDropdownKey), findsNothing);
        expect(find.byKey(OutputsSection.addRowButtonKey), findsNothing);
      },
    );

    testWidgets(
      'AC-001: Configure-outputs button initialises a return_code outputs block',
      (tester) async {
        ScriptOutputs? lastEmitted;
        bool received = false;
        await tester.pumpWidget(_hostWith(
          outputs: null,
          onChanged: (o) {
            received = true;
            lastEmitted = o;
          },
        ));
        await tester.tap(find.byKey(OutputsSection.enableButtonKey));
        await tester.pump();
        expect(received, isTrue);
        expect(lastEmitted, isNotNull);
        expect(lastEmitted!.mode, 'return_code');
        expect(lastEmitted!.map, isEmpty);
      },
    );

    testWidgets(
      'AC-001: mode dropdown, default field, and existing rows render for declared outputs',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
            defaultName: 'failed',
          ),
          onChanged: (_) {},
        ));
        expect(find.byKey(OutputsSection.modeDropdownKey), findsOneWidget);
        expect(find.byKey(OutputsSection.patternFieldKey(0)), findsOneWidget);
        expect(find.byKey(OutputsSection.nameFieldKey(0)), findsOneWidget);
        expect(find.byKey(OutputsSection.defaultFieldKey), findsOneWidget);
        // Pre-populated values are visible.
        expect(find.text('success'), findsOneWidget);
        expect(find.text('validated'), findsOneWidget);
        expect(find.text('failed'), findsOneWidget);
      },
    );

    testWidgets(
      'AC-001: Add output appends an empty row and emits ScriptOutputs',
      (tester) async {
        ScriptOutputs? last;
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(mode: 'return_code', map: {}),
          onChanged: (o) => last = o,
        ));
        await tester.tap(find.byKey(OutputsSection.addRowButtonKey));
        await tester.pump();
        // A fresh empty row appears — both fields are blank so onChanged
        // sees an unchanged ScriptOutputs (rows with empty fields are
        // intentionally skipped on compose).
        expect(find.byKey(OutputsSection.patternFieldKey(0)), findsOneWidget);
        expect(last, isNotNull);
        expect(last!.map, isEmpty);
      },
    );

    testWidgets(
      'AC-002: stdout mode rejects success/failure pattern with inline error',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'stdout',
            map: {'YES': 'yes_branch'},
          ),
          onChanged: (_) {},
        ));
        // Edit the pattern field to the reserved word `success`.
        await tester.enterText(
          find.byKey(OutputsSection.patternFieldKey(0)),
          'success',
        );
        await tester.pump();
        expect(find.byKey(OutputsSection.errorKey), findsOneWidget);
        expect(
          find.textContaining('reserved for return_code mode'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AC-002: duplicate output names surface an inline error',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'route_a', 'failure': 'route_b'},
          ),
          onChanged: (_) {},
        ));
        // Rename second row's output to match the first — duplicate.
        await tester.enterText(
          find.byKey(OutputsSection.nameFieldKey(1)),
          'route_a',
        );
        await tester.pump();
        expect(find.byKey(OutputsSection.errorKey), findsOneWidget);
        expect(
          find.textContaining("Duplicate output name 'route_a'"),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AC-004: surfaces an inline error when a referenced output is no longer declared',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
          ),
          referencedOutputs: const {'validated'},
          onChanged: (_) {},
        ));
        // Remove the only row that declares `validated` — a downstream node
        // still references it, so the section must surface a blocking error.
        await tester.tap(find.byKey(OutputsSection.deleteRowKey(0)));
        await tester.pump();
        expect(find.byKey(OutputsSection.errorKey), findsOneWidget);
        expect(
          find.textContaining("'validated' is still referenced"),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AC-004: no dangling-reference error when the node has no routing block',
      (tester) async {
        // A node without a `mode:` routing block (no outputs at all, or a
        // typed output schema) still exposes the implicit `output` channel,
        // so a downstream `${nodes.<node>.output}` reference is valid.
        await tester.pumpWidget(_hostWith(
          outputs: null,
          referencedOutputs: const {'output'},
          onChanged: (_) {},
        ));
        expect(find.byKey(OutputsSection.enableButtonKey), findsOneWidget);
        expect(find.byKey(OutputsSection.errorKey), findsNothing);
      },
    );

    testWidgets(
      'changing mode via dropdown emits updated outputs',
      (tester) async {
        ScriptOutputs? last;
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
          ),
          onChanged: (o) => last = o,
        ));
        await tester.tap(find.byKey(OutputsSection.modeDropdownKey));
        await tester.pumpAndSettle();
        // Two `stdout` entries appear: the dropdown menu item and the
        // currently-selected display. Tap the menu item explicitly via
        // `last` to avoid the ambiguity.
        await tester.tap(find.text('stdout').last);
        await tester.pumpAndSettle();
        expect(last, isNotNull);
        expect(last!.mode, 'stdout');
      },
    );

    testWidgets(
      'Remove button clears the outputs block (emits null)',
      (tester) async {
        ScriptOutputs? last = const ScriptOutputs(
          mode: 'return_code',
          map: {'success': 'validated'},
        );
        bool received = false;
        await tester.pumpWidget(_hostWith(
          outputs: last,
          onChanged: (o) {
            received = true;
            last = o;
          },
        ));
        await tester.tap(find.byKey(OutputsSection.disableButtonKey));
        await tester.pump();
        expect(received, isTrue);
        expect(last, isNull);
      },
    );

    // REQ-UI-023 feedback Bug #4: every keystroke in a field round-trips
    // through the parent, which re-emits a new `outputs` prop. The section
    // must keep its live TextEditingControllers so the caret stays at the
    // end of typed text; re-hydrating on every change would reset cursors
    // to position 0 and silently prepend each new character.
    testWidgets(
      'Bug #4 regression: typing into a pattern field appends to the end',
      (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: _StatefulHost(
              initialOutputs: const ScriptOutputs(
                mode: 'return_code',
                map: {},
              ),
            ),
          ),
        ));
        // Start by adding a row, then enter a name three characters at a
        // time. The parent will re-emit `outputs` after each keystroke, so
        // this exactly reproduces the prepend-bug scenario.
        await tester.tap(find.byKey(OutputsSection.addRowButtonKey));
        await tester.pump();
        final patternField = find.byKey(OutputsSection.patternFieldKey(0));
        await tester.enterText(patternField, 'success');
        await tester.pump();
        final nameField = find.byKey(OutputsSection.nameFieldKey(0));
        await tester.enterText(nameField, 'val');
        await tester.pump();
        // Simulate the user adding letters one at a time after the initial
        // text — Flutter's enterText overwrites the controller, so we emulate
        // typing by setting progressively longer strings and asserting the
        // controller mirrors the latest, not a prepended permutation.
        final nameCtrl = tester.widget<TextField>(nameField).controller!;
        expect(nameCtrl.text, 'val');
        // Caret must be at the end after typing.
        expect(nameCtrl.selection.baseOffset, nameCtrl.text.length);
        // Now extend further — each call simulates the user continuing to type.
        await tester.enterText(nameField, 'valid');
        await tester.pump();
        expect(nameCtrl.text, 'valid');
        await tester.enterText(nameField, 'validated');
        await tester.pump();
        expect(nameCtrl.text, 'validated');
        // The pattern field's text must also remain intact across the
        // rebuilds triggered by edits on the sibling field.
        final patternCtrl = tester.widget<TextField>(patternField).controller!;
        expect(patternCtrl.text, 'success');
      },
    );

    // REQ-UI-023 feedback Bug #4 (companion): selecting a different node
    // must re-hydrate the section so the fields reflect the newly-selected
    // node's outputs. This is the case that *should* trigger a re-build.
    testWidgets(
      'switching nodeId rehydrates the section from the new outputs',
      (tester) async {
        Widget host(String nodeId, ScriptOutputs? outputs) {
          return MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(8),
                child: OutputsSection(
                  nodeId: nodeId,
                  outputs: outputs,
                  referencedOutputs: const {},
                  onChanged: (_) {},
                ),
              ),
            ),
          );
        }
        await tester.pumpWidget(host(
          'node-a',
          const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
            defaultName: 'failed_a',
          ),
        ));
        expect(find.text('validated'), findsOneWidget);
        expect(find.text('failed_a'), findsOneWidget);
        // Switch to a different node with different outputs — the section
        // must drop the stale controllers and rebuild from the new outputs.
        await tester.pumpWidget(host(
          'node-b',
          const ScriptOutputs(
            mode: 'stdout',
            map: {'YES': 'yes_branch'},
            defaultName: 'no_branch',
          ),
        ));
        expect(find.text('yes_branch'), findsOneWidget);
        expect(find.text('no_branch'), findsOneWidget);
        // The previous node's values are gone.
        expect(find.text('validated'), findsNothing);
        expect(find.text('failed_a'), findsNothing);
      },
    );

    // REQ-UI-023 feedback Bug #5: under `return_code` the runtime in
    // `runner._match_return_code` only selects integer-literal keys (compared
    // against the exit code) or the reserved words `success`/`failure`.
    // Free-form strings (`validated`, `xyzzy`, …) parse fine but never fire,
    // producing a silent dead-branch. The pattern field must surface the
    // violation via Material's per-row `errorText` so the user sees the
    // standard red outline + inline hint instead of a custom red rectangle.
    testWidgets(
      'Bug #5: return_code mode flags non-integer non-reserved pattern via per-row errorText',
      (tester) async {
        ScriptOutputs? last;
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
          ),
          onChanged: (o) => last = o,
        ));
        // Type a free-form pattern that the runtime cannot match.
        await tester.enterText(
          find.byKey(OutputsSection.patternFieldKey(0)),
          'validated',
        );
        await tester.pump();
        // The per-row TextField now exposes an errorText set on the
        // InputDecoration. The section-level error region stays empty —
        // unreachable patterns are surfaced inline on the offending row.
        final patternField = tester.widget<TextField>(
          find.byKey(OutputsSection.patternFieldKey(0)),
        );
        expect(patternField.decoration?.errorText, isNotNull);
        expect(
          patternField.decoration!.errorText,
          contains("integer or 'success'/'failure'"),
        );
        // The section still emits — matching the existing dangling-reference
        // behaviour where the model reflects the visible state and the
        // controller blocks save at the upstream gate.
        expect(last, isNotNull);
      },
    );

    testWidgets(
      'Bug #5: return_code mode accepts integer-literal and reserved-word patterns without per-row error',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated', '42': 'special'},
          ),
          onChanged: (_) {},
        ));
        for (final index in [0, 1]) {
          final field = tester.widget<TextField>(
            find.byKey(OutputsSection.patternFieldKey(index)),
          );
          expect(field.decoration?.errorText, isNull);
        }
      },
    );

    testWidgets(
      'Bug #5: stdout mode tolerates non-integer patterns (per-row error cleared after mode switch)',
      (tester) async {
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated'},
          ),
          onChanged: (_) {},
        ));
        // Type a free-form pattern — per-row error appears under return_code.
        await tester.enterText(
          find.byKey(OutputsSection.patternFieldKey(0)),
          'YES',
        );
        await tester.pump();
        var patternField = tester.widget<TextField>(
          find.byKey(OutputsSection.patternFieldKey(0)),
        );
        expect(patternField.decoration?.errorText, isNotNull);
        // Switch the mode to stdout — the runtime now matches arbitrary
        // strings against the last stdout line, so `YES` is legitimate. The
        // per-row error must clear.
        await tester.tap(find.byKey(OutputsSection.modeDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('stdout').last);
        await tester.pumpAndSettle();
        patternField = tester.widget<TextField>(
          find.byKey(OutputsSection.patternFieldKey(0)),
        );
        expect(patternField.decoration?.errorText, isNull);
      },
    );

    testWidgets(
      'AC-005 unit: switching mode then renaming output emits new state',
      (tester) async {
        final received = <ScriptOutputs?>[];
        await tester.pumpWidget(_hostWith(
          outputs: const ScriptOutputs(
            mode: 'return_code',
            map: {'success': 'validated', 'failure': 'failed'},
          ),
          onChanged: received.add,
        ));
        // Switch to stdout mode.
        await tester.tap(find.byKey(OutputsSection.modeDropdownKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('stdout').last);
        await tester.pumpAndSettle();
        // In stdout mode, the existing `success`/`failure` patterns are
        // rejected at edit time — the inline error is visible.
        expect(find.byKey(OutputsSection.errorKey), findsOneWidget);
        // Rewrite patterns to `YES`/`NO` and outputs to `yes_branch`/`no_branch`.
        await tester.enterText(
          find.byKey(OutputsSection.patternFieldKey(0)),
          'YES',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(OutputsSection.nameFieldKey(0)),
          'yes_branch',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(OutputsSection.patternFieldKey(1)),
          'NO',
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(OutputsSection.nameFieldKey(1)),
          'no_branch',
        );
        await tester.pump();
        // Last emitted outputs reflect the new mapping cleanly.
        expect(received.last, isNotNull);
        expect(received.last!.mode, 'stdout');
        expect(received.last!.map, {'YES': 'yes_branch', 'NO': 'no_branch'});
        // Error message is gone now that reserved words no longer apply.
        expect(find.byKey(OutputsSection.errorKey), findsNothing);
      },
    );
  });
}

// Test harness that mirrors how [NodePropertyPanel] hosts [OutputsSection]:
// each [OutputsSection.onChanged] callback updates the host's stored outputs
// and triggers a rebuild, so the section receives a fresh `widget.outputs`
// value on the next pump. Used to exercise the prepend-typing regression
// (feedback Bug #4) under the full re-render loop.
class _StatefulHost extends StatefulWidget {
  const _StatefulHost({required this.initialOutputs});

  final ScriptOutputs? initialOutputs;

  @override
  State<_StatefulHost> createState() => _StatefulHostState();
}

class _StatefulHostState extends State<_StatefulHost> {
  late ScriptOutputs? _outputs = widget.initialOutputs;

  @override
  Widget build(BuildContext context) {
    return OutputsSection(
      nodeId: 'stable-node',
      outputs: _outputs,
      referencedOutputs: const <String>{},
      onChanged: (next) => setState(() => _outputs = next),
    );
  }
}
