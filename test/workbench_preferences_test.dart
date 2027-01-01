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

import 'package:artalized_ui/src/shell/workbench_destination.dart';
import 'package:artalized_ui/src/shell/workbench_location.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('WorkbenchState', () {
    test('defaults to no recorded location, standard geometry', () {
      final state = WorkbenchState.defaults();
      expect(state.location, isNull);
      expect(state.sidebarWidth, greaterThan(0));
      expect(state.sidebarCollapsed, isFalse);
      expect(state.bottomPanelHeight, greaterThan(0));
      expect(state.bottomPanelCollapsed, isTrue);
      expect(state.editorInspectorWidth, 320);
    });

    test('round-trips through map', () {
      final original = WorkbenchState(
        location: const WorkbenchLocation.page(
          WorkbenchPage(
            id: 'runMonitor:run-1',
            kind: WorkbenchPageKind.runMonitor,
            title: 'Run #1',
            pipelineId: 'pipeline-1',
            runId: 'run-1',
            nodeId: 'build',
          ),
        ),
        sidebarWidth: 320,
        sidebarCollapsed: true,
        bottomPanelHeight: 180,
        bottomPanelCollapsed: false,
        editorInspectorWidth: 400,
      );
      final restored = WorkbenchState.fromMap(original.toMap());
      expect(restored, original);
    });

    test(
      'fromMap falls back to the default editor inspector width on a '
      'corrupt (non-numeric) value',
      () {
        final state = WorkbenchState.fromMap(<String, dynamic>{
          'editorInspectorWidth': 'not-a-number',
        });
        expect(state.editorInspectorWidth, 320);
      },
    );

    test('ignores a thread dock geometry saved by an older session and never '
        'writes it back (REQ-UI-129 AC-004)', () {
      final restored = WorkbenchState.fromMap(<String, dynamic>{
        'sidebarWidth': 300.0,
        'threadDockWidth': 410.0,
        'threadDockCollapsed': false,
      });

      expect(restored.sidebarWidth, 300);
      expect(restored, WorkbenchState.defaults().copyWith(sidebarWidth: 300));
      final written = restored.toMap();
      expect(written.containsKey('threadDockWidth'), isFalse);
      expect(written.containsKey('threadDockCollapsed'), isFalse);
    });

    test('monitorInspectorWidth is null until set and round-trips once set '
        '(REQ-UI-125 AC-003)', () {
      expect(WorkbenchState.defaults().monitorInspectorWidth, isNull);

      final saved = WorkbenchState.defaults().copyWith(
        monitorInspectorWidth: 410,
      );
      expect(saved.monitorInspectorWidth, 410);
      expect(WorkbenchState.fromMap(saved.toMap()), saved);
      expect(saved.copyWith(sidebarWidth: 300).monitorInspectorWidth, 410);
    });

    test('fromMap reads a corrupt monitor inspector width as never set '
        '(REQ-UI-125 AC-003)', () {
      final state = WorkbenchState.fromMap(<String, dynamic>{
        'monitorInspectorWidth': 'not-a-number',
      });
      expect(state.monitorInspectorWidth, isNull);
    });

    test('copyWith on editorInspectorWidth leaves sibling fields untouched', () {
      final original = WorkbenchState.defaults();
      final updated = original.copyWith(editorInspectorWidth: 450);
      expect(updated.editorInspectorWidth, 450);
      expect(updated.sidebarWidth, original.sidebarWidth);
      expect(updated.bottomPanelHeight, original.bottomPanelHeight);
      expect(updated.location, original.location);
    });

    test('copyWith replaces only specified fields', () {
      final original = WorkbenchState.defaults();
      final updated = original.copyWith(sidebarWidth: 400);
      expect(updated.sidebarWidth, 400);
      expect(updated.location, original.location);
    });

    test('fromMap reads a location it cannot place as none recorded', () {
      for (final location in <Object?>[
        null,
        'not-a-map',
        <String, dynamic>{'destination': 'projectOverview'},
        <String, dynamic>{
          'page': <String, dynamic>{'kind': 'runMonitor'}, // missing id
        },
        <String, dynamic>{
          'page': <String, dynamic>{'id': 'x', 'kind': 'not-a-real-kind'},
        },
      ]) {
        expect(
          WorkbenchState.fromMap(<String, dynamic>{
            'location': location,
          }).location,
          isNull,
          reason: '$location',
        );
      }
    });

    test(
      'fromMap tolerates missing/malformed geometry with typed defaults',
      () {
        final state = WorkbenchState.fromMap(<String, dynamic>{});
        expect(state, WorkbenchState.defaults());
      },
    );
  });

  group('WorkbenchPreferences', () {
    test('load returns defaults when no value stored', () async {
      final prefs = WorkbenchPreferences();
      final state = await prefs.load('project-1');
      expect(state, WorkbenchState.defaults());
    });

    test('save then load round-trips state', () async {
      final prefs = WorkbenchPreferences();
      final stored = WorkbenchState.defaults().copyWith(
        location: const WorkbenchLocation.destination(
          WorkbenchDestination.settings,
        ),
        sidebarWidth: 350,
      );
      await prefs.save('project-1', stored);
      final loaded = await prefs.load('project-1');
      expect(loaded, stored);
    });

    test(
      'concurrent updates of different fields both survive (bug-007)',
      () async {
        final prefs = WorkbenchPreferences();
        const location = WorkbenchLocation.page(
          WorkbenchPage(
            id: 'runMonitor:run-1',
            kind: WorkbenchPageKind.runMonitor,
            title: 'Run',
            runId: 'run-1',
            nodeId: 'build',
          ),
        );
        // Started in the same frame, as a node selection and the bottom
        // panel's auto-expand are: neither may discard the other's field.
        await Future.wait([
          prefs.update(
            'project-1',
            (onDisk) => onDisk.copyWith(location: location),
          ),
          prefs.update(
            'project-1',
            (onDisk) => onDisk.copyWith(bottomPanelCollapsed: false),
          ),
        ]);

        final loaded = await prefs.load('project-1');
        expect(loaded.location, location);
        expect(loaded.bottomPanelCollapsed, isFalse);
      },
    );

    test('isolates state per project id', () async {
      final prefs = WorkbenchPreferences();
      final stateA = WorkbenchState.defaults().copyWith(sidebarWidth: 300);
      final stateB = WorkbenchState.defaults().copyWith(sidebarWidth: 500);

      await prefs.save('project-A', stateA);
      await prefs.save('project-B', stateB);

      expect(await prefs.load('project-A'), stateA);
      expect(await prefs.load('project-B'), stateB);
      expect(await prefs.load('project-C'), WorkbenchState.defaults());
    });

    test('load returns defaults on malformed JSON', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'workbench/project-1': 'not-json',
      });
      final prefs = WorkbenchPreferences();
      final state = await prefs.load('project-1');
      expect(state, WorkbenchState.defaults());
    });
  });
}
