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

import 'package:artalized_ui/src/shortcuts/command_palette_entries.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-085 task-03: pure logic coverage for `filterPaletteEntries` against
// hand-built entry lists -- no widget pump. Mirrors task-03's required
// coverage: non-adjacent query match, score-order, kind/title tie-break, the
// entry cap, and the empty-query case.

PaletteEntry _entry({
  required String id,
  required String title,
  required String category,
  String? subtitle,
}) {
  return PaletteEntry(
    id: id,
    title: title,
    category: category,
    subtitle: subtitle,
    icon: Icons.circle,
    execute: () {},
  );
}

void main() {
  group('filterPaletteEntries', () {
    test('matches a non-adjacent (subsequence) query', () {
      final entries = [
        _entry(id: '1', title: 'Pipeline Alpha', category: 'Pipelines'),
      ];

      final result = filterPaletteEntries(entries, 'ppa');

      expect(result, hasLength(1));
      expect(result.single.id, '1');
    });

    test('the higher-scoring entry sorts first', () {
      final entries = [
        _entry(id: 'weak', title: 'zzz-alpha-zzz', category: 'Pipelines'),
        _entry(id: 'strong', title: 'alpha', category: 'Pipelines'),
      ];

      final result = filterPaletteEntries(entries, 'alpha');

      expect(result.map((e) => e.id), ['strong', 'weak']);
    });

    test('ties break by category order then by title', () {
      final entries = [
        _entry(id: 'run', title: 'match', category: 'Runs'),
        _entry(id: 'incident', title: 'match', category: 'Incidents'),
        _entry(id: 'action', title: 'match', category: 'Actions'),
        _entry(id: 'project', title: 'match', category: 'Projects'),
        _entry(id: 'pipeline', title: 'match', category: 'Pipelines'),
      ];

      final result = filterPaletteEntries(entries, 'match');

      expect(result.map((e) => e.id), [
        'action',
        'project',
        'pipeline',
        'run',
        'incident',
      ]);
    });

    test('same-category ties break by title', () {
      final entries = [
        _entry(id: 'b', title: 'bravo', category: 'Pipelines'),
        _entry(id: 'a', title: 'alpha', category: 'Pipelines'),
      ];

      final result = filterPaletteEntries(entries, 'a');

      expect(result.map((e) => e.id), ['a', 'b']);
    });

    test('the result is capped at paletteEntryCap entries', () {
      final entries = [
        for (var i = 0; i < paletteEntryCap + 10; i++)
          _entry(
            id: 'entry-$i',
            title: 'match-${i.toString().padLeft(3, '0')}',
            category: 'Pipelines',
          ),
      ];

      final result = filterPaletteEntries(entries, 'match');

      expect(result, hasLength(paletteEntryCap));
    });

    test('an empty query returns everything up to the cap', () {
      final entries = [
        for (var i = 0; i < paletteEntryCap + 10; i++)
          _entry(
            id: 'entry-$i',
            title: 'entry-${i.toString().padLeft(3, '0')}',
            category: 'Pipelines',
          ),
      ];

      final result = filterPaletteEntries(entries, '');

      expect(result, hasLength(paletteEntryCap));
    });

    test('falls back to the subtitle when the title alone does not match', () {
      final entries = [
        _entry(
          id: 'run-1',
          title: 'run-9f2c',
          category: 'Runs',
          subtitle: 'Alpha Pipeline',
        ),
      ];

      final result = filterPaletteEntries(entries, 'alpha');

      expect(result, hasLength(1));
      expect(result.single.id, 'run-1');
    });

    test('a query matching no entry returns an empty list', () {
      final entries = [_entry(id: '1', title: 'Alpha', category: 'Pipelines')];

      final result = filterPaletteEntries(entries, 'zzzzz');

      expect(result, isEmpty);
    });
  });
}
