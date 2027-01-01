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
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('REQ-UI-044 FB-001: live server-shaped payload parses with run_state', () {
    final dagJson = {
      'run_id': 'run-x',
      'pipeline_id': 'p-x',
      'dag_snapshot_id': 'snap-x',
      'nodes': [
        {
          'id': 'begin',
          'type': 'start',
          'name': 'begin',
          'run_state': 'completed',
          'failure_reason': null,
        },
        {
          'id': 'hitl_source_branch',
          'type': 'hitl',
          'name': 'Source Branch',
          'run_state': 'hitl_needed',
          'failure_reason': null,
        },
        {
          'id': 'check_preconditions',
          'type': 'script',
          'name': 'Check Preconditions',
          'run_state': null,
          'failure_reason': null,
        },
      ],
      'edges': <Map<String, dynamic>>[],
    };

    final snapshot = DagSnapshot.fromJson(dagJson);
    final begin = snapshot.nodes.firstWhere((n) => n.id == 'begin');
    final hitl =
        snapshot.nodes.firstWhere((n) => n.id == 'hitl_source_branch');
    final script =
        snapshot.nodes.firstWhere((n) => n.id == 'check_preconditions');

    expect(begin.state, DagNodeState.completed,
        reason: 'begin run_state="completed" should parse as completed');
    expect(hitl.state, DagNodeState.hitlNeeded,
        reason: 'hitl_source_branch run_state="hitl_needed" should parse as hitlNeeded');
    expect(hitl.requiresHitl, isTrue);
    expect(script.state, DagNodeState.idle,
        reason: 'null run_state should fall through to idle');
  });
}
