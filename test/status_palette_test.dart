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

// REQ-UI-081 AC-003: one run-state palette rendering identically across
// every surface. Before this file, four independent mappings computed a
// run-state colour and disagreed on the fringe states (`hitlNeeded`,
// `cancelled`, `paused` fell through to no badge at all in
// `DagNodeWidget._stateBadge`). These tests pin four separate claims that
// each, individually, closed a gap the old code left open:
//   1. totality over DagNodeState (nothing silently drops to a sentinel),
//   2. the visually-distinct terminal/live states are actually distinct
//      colours, not coincidentally-equal ones,
//   3. the run-status *string* key space (`pipeline_overview_screen.dart`'s
//      vocabulary) reconciles onto the enum key space with no drift, and
//   4. two real call sites (DagNodeWidget's state badge,
//      ProjectOverviewTab's available-tile Badge) actually render the
//      palette's colour, not just agree with it in the abstract.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/widgets/status_dot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_editor_launch_service.dart';
import '../integration_test/helpers/fake_pipeline_overview_api_service.dart';

const _testProject = Project(
  id: 'proj-status-palette',
  name: 'Status Palette Project',
  workspacePath: '/tmp/status-palette',
  createdAt: '2026-01-01T00:00:00Z',
  updatedAt: '2026-01-01T00:00:00Z',
  status: 'idle',
);

void main() {
  group('Totality: every DagNodeState resolves via the exhaustive switch, '
      'in both themes', () {
    for (final palette in [
      (name: 'dark', palette: StatusPalette.dark),
      (name: 'light', palette: StatusPalette.light),
    ]) {
      test(
          '${palette.name}: hitlNeeded, cancelled and paused each render '
          'their own colour -- none fall through to a dropped/transparent '
          'badge as DagNodeWidget._stateBadge used to before this '
          'requirement', () {
        final p = palette.palette;
        expect(p.forState(DagNodeState.hitlNeeded), p.waitingForHuman);
        expect(p.forState(DagNodeState.cancelled), p.cancelled);
        expect(p.forState(DagNodeState.paused), p.paused);
      });

      test('${palette.name}: idle is the one deliberate hollow/pending '
          'render (transparent fill)', () {
        expect(palette.palette.forState(DagNodeState.idle), Colors.transparent);
      });

      test('${palette.name}: every DagNodeState.values member is covered '
          '(compiles + resolves) with no exceptions thrown', () {
        for (final state in DagNodeState.values) {
          expect(() => palette.palette.forState(state), returnsNormally);
          expect(() => palette.palette.iconForState(state), returnsNormally);
        }
      });
    }
  });

  group('Distinctness: the live/terminal states render as visually '
      'distinct colours, in both themes', () {
    for (final palette in [
      (name: 'dark', palette: StatusPalette.dark),
      (name: 'light', palette: StatusPalette.light),
    ]) {
      test(palette.name, () {
        final p = palette.palette;
        final distinct = <String, Color>{
          'running': p.running,
          'succeeded': p.succeeded,
          'failed': p.failed,
          'skipped': p.skipped,
          'waitingForHuman': p.waitingForHuman,
          // REQ-UI-114: never the running blue, nor a REQ-UI-078 outcome hue.
          'recovering': p.recovering,
        };
        final entries = distinct.entries.toList();
        for (var i = 0; i < entries.length; i++) {
          for (var j = i + 1; j < entries.length; j++) {
            expect(
              entries[i].value,
              isNot(equals(entries[j].value)),
              reason:
                  '${entries[i].key} and ${entries[j].key} must render as '
                  'different colours in the ${palette.name} theme',
            );
          }
        }
      });
    }
  });

  group('Key-space reconciliation: forRunStatus onto forState, no drift', () {
    for (final palette in [
      (name: 'dark', palette: StatusPalette.dark),
      (name: 'light', palette: StatusPalette.light),
    ]) {
      final p = palette.palette;

      test('${palette.name}: completed', () {
        expect(p.forRunStatus('completed'), p.forState(DagNodeState.completed));
      });

      test('${palette.name}: running and retrying both resolve to running',
          () {
        expect(p.forRunStatus('running'), p.forState(DagNodeState.running));
        expect(p.forRunStatus('retrying'), p.forState(DagNodeState.running));
        expect(p.forRunStatus('running'), p.forRunStatus('retrying'));
      });

      test('${palette.name}: failed', () {
        expect(p.forRunStatus('failed'), p.forState(DagNodeState.failed));
      });

      test('${palette.name}: cancelled, skipped, hitl_needed', () {
        expect(p.forRunStatus('cancelled'), p.forState(DagNodeState.cancelled));
        expect(p.forRunStatus('skipped'), p.forState(DagNodeState.skipped));
        expect(
          p.forRunStatus('hitl_needed'),
          p.forState(DagNodeState.hitlNeeded),
        );
      });

      test('${palette.name}: registered and pending both resolve to idle '
          '(pending/hollow render), by design', () {
        expect(p.forRunStatus('registered'), p.forState(DagNodeState.idle));
        expect(p.forRunStatus('pending'), p.forState(DagNodeState.idle));
      });
    }
  });

  group('Cross-surface identity: real widgets render the palette colour, '
      'not merely agree with it on paper', () {
    testWidgets('DagNodeWidget state badge icon colour equals '
        'StatusPalette.forState for the same state', (tester) async {
      const node = DagNode(
        id: 'deploy',
        label: 'Deploy',
        kind: DagNodeKind.script,
        state: DagNodeState.hitlNeeded,
      );
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(body: DagNodeWidget(node: node)),
      ));
      await tester.pumpAndSettle();

      final icon = tester.widget<Icon>(
        find.byKey(DagNodeWidget.stateBadgeKey('deploy')),
      );
      expect(icon.color, AppTokens.dark.status.forState(DagNodeState.hitlNeeded));
    });

    testWidgets('ProjectOverviewTab available-tile status dot colour equals '
        "StatusPalette.forRunStatus for the pipeline's status",
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final controller = PipelineOverviewController(
        projectId: _testProject.id,
        api: FakePipelineOverviewApiService(
          initialPipelines: const [
            Pipeline(
              id: 'p1',
              pipelineConfig: 'p1.yaml',
              status: 'failed',
              userInvocable: true,
            ),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Provider<EditorLaunchServiceFactory>.value(
          value: () => FakeEditorLaunchService(available: false),
          child: ChangeNotifierProvider<PipelineOverviewController>.value(
            value: controller,
            child: ProjectOverviewTab(project: _testProject),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // REQ-UI-097 AC-008: the dot is a StatusDot (colour plus icon).
      final dot = tester.widget<Container>(
        find.descendant(
          of: find.descendant(
            of: find.byKey(ProjectOverviewTab.availableTileKey),
            matching: find.byType(StatusDot),
          ),
          matching: find.byType(Container),
        ),
      );
      final decoration = dot.decoration! as BoxDecoration;
      expect(decoration.color, AppTokens.dark.status.forRunStatus('failed'));
    });
  });
}
