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
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-044 FB-001: when the server broadcasts a state transition for a
// REQ-PIPELINE-029 node, the payload carries `node_id` as the engine storage
// key (a UUID) and `short_id` as the author-facing alias that keys the
// `runs.dag` snapshot. The client must dispatch on `short_id` — matching
// against the UUID never resolves to a snapshot node, leaving the UI stuck
// on the snapshot's initial state.

void main() {
  group('REQ-UI-044 FB-001: broadcast dispatch uses short_id', () {
    test('DagNodeStateChange.fromJson prefers short_id over node_id', () {
      final change = DagNodeStateChange.fromJson({
        'run_id': 'run-x',
        'node_id': '0f421129-3d96-464c-acbe-07f7910833ae',
        'short_id': 'hitl_source_branch',
        'node_run_id': 'nr-x',
        'state': 'completed',
      });
      expect(change.nodeId, 'hitl_source_branch');
      expect(change.state, DagNodeState.completed);
    });

    test(
        'DagNodeStateChange.fromJson falls back to node_id when short_id is '
        'absent (legacy server)', () {
      final change = DagNodeStateChange.fromJson({
        'run_id': 'run-x',
        'node_id': 'legacy-short',
        'state': 'running',
      });
      expect(change.nodeId, 'legacy-short');
    });

    test('HitlPendingItem.fromJson prefers short_id over node_id', () {
      final item = HitlPendingItem.fromJson({
        'run_id': 'run-x',
        'node_id': '0f421129-3d96-464c-acbe-07f7910833ae',
        'short_id': 'hitl_source_branch',
        'node_run_id': 'nr-x',
        'node_label': 'Source Branch',
        'created_at': '2026-05-17T13:25:25Z',
      });
      expect(item.nodeId, 'hitl_source_branch');
      expect(item.nodeRunId, 'nr-x');
    });

    test(
        'DagSnapshot.withNodeState applied with a short_id-bearing change '
        'updates the matching short_id node', () {
      final snapshot = DagSnapshot.fromJson({
        'run_id': 'run-x',
        'nodes': [
          {
            'id': 'hitl_source_branch',
            'type': 'hitl',
            'name': 'Source Branch',
            'run_state': 'hitl_needed',
          },
        ],
        'edges': <Map<String, dynamic>>[],
      });
      final change = DagNodeStateChange.fromJson({
        'run_id': 'run-x',
        'node_id': '0f421129-3d96-464c-acbe-07f7910833ae',
        'short_id': 'hitl_source_branch',
        'node_run_id': 'nr-x',
        'state': 'completed',
      });
      final updated = snapshot.withNodeState(change.nodeId, change.state);
      expect(updated.nodes.single.state, DagNodeState.completed);
    });
  });
}
