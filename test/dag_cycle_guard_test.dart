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

import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/widgets/dag_renderer.dart';
import 'package:flutter_test/flutter_test.dart';

// Regression tests for bug-001: the DAG layout must never hard-freeze the UI
// thread, even when the server emits a malformed (cyclic) edge set.

DagSnapshot _snap(List<Map<String, dynamic>> nodes, List<Map<String, String>> edges) =>
    DagSnapshot.fromJson({'run_id': 'r', 'nodes': nodes, 'edges': edges});

void main() {
  test('computeDagLevels terminates on a cyclic edge set (no infinite recursion)', () {
    // A -> B -> C -> A is a cycle. Before the visited-set guard, _assignLevel
    // recursed forever here and froze the whole window. It must now terminate.
    final snapshot = _snap(
      [
        {'id': 'a', 'type': 'script', 'name': 'A'},
        {'id': 'b', 'type': 'script', 'name': 'B'},
        {'id': 'c', 'type': 'script', 'name': 'C'},
      ],
      [
        {'source': 'a', 'target': 'b'},
        {'source': 'b', 'target': 'c'},
        {'source': 'c', 'target': 'a'},
      ],
    );

    // The assertion that matters is that this call RETURNS at all.
    final levels = computeDagLevels(snapshot);
    final allIds = levels.expand((l) => l).map((n) => n.id).toSet();
    expect(allIds, {'a', 'b', 'c'}, reason: 'every node must still be placed');
  });

  test('self-loop edge does not freeze layout', () {
    final snapshot = _snap(
      [
        {'id': 'a', 'type': 'script', 'name': 'A'},
      ],
      [
        {'source': 'a', 'target': 'a'},
      ],
    );
    final levels = computeDagLevels(snapshot);
    expect(levels.expand((l) => l).map((n) => n.id), contains('a'));
  });
}
