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
import 'package:artalized_ui/src/shell/workbench_destinations.dart';
import 'package:artalized_ui/src/shell/workbench_preferences.dart';
import 'package:artalized_ui/src/shell/workbench_page.dart';
import 'package:artalized_ui/src/shell/workbench_page_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// REQ-UI-128 AC-001: a rail destination replaces the main view.
const _run = WorkbenchPage(
  id: 'runMonitor:run-1',
  kind: WorkbenchPageKind.runMonitor,
  title: 'recipe-check',
  pipelineId: 'recipe-check',
  runId: 'run-1',
);

void main() {
  WorkbenchPageController build() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = WorkbenchPageController(
      projectId: 'proj-1',
      preferences: WorkbenchPreferences(),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  group('WorkbenchDestinations', () {
    test('select shows each destination', () {
      final controller = build();

      for (final destination in WorkbenchDestination.values) {
        WorkbenchDestinations.select(controller, destination);
        expect(controller.activeDestination, destination);
        expect(controller.activePage, isNull);
      }
    });

    test('a destination replaces a run and a run a destination', () {
      final controller = build()..open(_run);
      expect(controller.activePage, _run);
      expect(controller.activeDestination, isNull);

      WorkbenchDestinations.select(controller, WorkbenchDestination.settings);
      expect(controller.activePage, isNull);
      expect(controller.activeDestination, WorkbenchDestination.settings);

      controller.open(_run);
      expect(controller.activePage, _run);
      expect(controller.activeDestination, isNull);
    });

    test('destinations flag the desktop-only ones the compact shell refuses', () {
      expect(
        WorkbenchDestination.values.where((d) => d.isDesktopOnly),
        [WorkbenchDestination.packs, WorkbenchDestination.settings],
      );
    });

    test('fromName round-trips names and rejects unknown values', () {
      for (final destination in WorkbenchDestination.values) {
        expect(WorkbenchDestination.fromName(destination.name), destination);
      }
      expect(WorkbenchDestination.fromName('projectOverview'), isNull);
      expect(WorkbenchDestination.fromName(null), isNull);
    });
  });
}
