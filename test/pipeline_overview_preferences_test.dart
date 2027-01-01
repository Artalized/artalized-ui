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

import 'package:artalized_ui/src/pipelines/pipeline_overview_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('PipelineOverviewState', () {
    test('defaults to manual mode, empty order, hide non-invocable', () {
      final state = PipelineOverviewState.defaults();
      expect(state.sortMode, PipelineSortMode.manual);
      expect(state.manualOrder, isEmpty);
      expect(state.showNonInvocable, isFalse);
    });

    test('round-trips through map', () {
      const original = PipelineOverviewState(
        sortMode: PipelineSortMode.alphabetical,
        manualOrder: ['p1', 'p2', 'p3'],
        showNonInvocable: true,
      );
      final restored = PipelineOverviewState.fromMap(original.toMap());
      expect(restored, original);
    });

    test('copyWith replaces only specified fields', () {
      const original = PipelineOverviewState(
        sortMode: PipelineSortMode.manual,
        manualOrder: ['p1'],
        showNonInvocable: false,
      );
      final updated = original.copyWith(sortMode: PipelineSortMode.alphabetical);
      expect(updated.sortMode, PipelineSortMode.alphabetical);
      expect(updated.manualOrder, original.manualOrder);
      expect(updated.showNonInvocable, original.showNonInvocable);
    });

    test('fromMap tolerates unknown sortMode value', () {
      final state = PipelineOverviewState.fromMap(<String, dynamic>{
        'sortMode': 'random',
        'manualOrder': <String>[],
        'showNonInvocable': false,
      });
      expect(state.sortMode, PipelineSortMode.manual);
    });

    test('fromMap tolerates non-string entries in manualOrder', () {
      final state = PipelineOverviewState.fromMap(<String, dynamic>{
        'sortMode': 'manual',
        'manualOrder': <Object?>['p1', 42, null, 'p2'],
        'showNonInvocable': false,
      });
      expect(state.manualOrder, ['p1', 'p2']);
    });
  });

  group('PipelineOverviewPreferences', () {
    test('load returns defaults when no value stored', () async {
      final prefs = PipelineOverviewPreferences();
      final state = await prefs.load('project-1');
      expect(state, PipelineOverviewState.defaults());
    });

    test('save then load round-trips state', () async {
      final prefs = PipelineOverviewPreferences();
      const stored = PipelineOverviewState(
        sortMode: PipelineSortMode.alphabetical,
        manualOrder: ['p2', 'p1'],
        showNonInvocable: true,
      );
      await prefs.save('project-1', stored);
      final loaded = await prefs.load('project-1');
      expect(loaded, stored);
    });

    test('isolates state per project id', () async {
      final prefs = PipelineOverviewPreferences();
      const stateA = PipelineOverviewState(
        sortMode: PipelineSortMode.alphabetical,
        manualOrder: ['p1'],
        showNonInvocable: true,
      );
      const stateB = PipelineOverviewState(
        sortMode: PipelineSortMode.manual,
        manualOrder: ['p9', 'p8'],
        showNonInvocable: false,
      );
      await prefs.save('project-A', stateA);
      await prefs.save('project-B', stateB);

      expect(await prefs.load('project-A'), stateA);
      expect(await prefs.load('project-B'), stateB);
      expect(await prefs.load('project-C'), PipelineOverviewState.defaults());
    });

    test('load returns defaults on malformed JSON', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'pipeline_overview/project-1': 'not-json',
      });
      final prefs = PipelineOverviewPreferences();
      final state = await prefs.load('project-1');
      expect(state, PipelineOverviewState.defaults());
    });
  });
}
