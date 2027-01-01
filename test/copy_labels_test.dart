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

void main() {
  group('nodeStateLabel', () {
    const expected = {
      DagNodeState.idle: 'Pending',
      DagNodeState.running: 'Running',
      DagNodeState.hitlNeeded: 'Waiting for you',
      DagNodeState.completed: 'Succeeded',
      DagNodeState.failed: 'Failed',
      DagNodeState.paused: 'Paused',
      DagNodeState.cancelled: 'Cancelled',
      DagNodeState.skipped: 'Skipped',
      DagNodeState.incomplete: 'Incomplete',
      DagNodeState.recovering: 'Recovering',
    };

    for (final state in DagNodeState.values) {
      test('maps $state', () {
        expect(nodeStateLabel(state), expected[state]);
      });
    }
  });

  group('runStatusLabel', () {
    const expected = {
      'pending': 'Pending',
      'registered': 'Not started',
      'running': 'Running',
      'retrying': 'Retrying',
      'hitl_needed': 'Waiting for you',
      'completed': 'Succeeded',
      'succeeded': 'Succeeded',
      'failed': 'Failed',
      'paused': 'Paused',
      'cancelled': 'Cancelled',
      'skipped': 'Skipped',
      'incomplete': 'Incomplete',
      'recovering': 'Recovering',
    };

    expected.forEach((status, label) {
      test('maps known key "$status"', () {
        expect(runStatusLabel(status), label);
      });
    });

    test('humanizes an unknown key', () {
      expect(runStatusLabel('some_unknown_status'), 'Some unknown status');
    });

    test('humanizes an unknown single-word key', () {
      expect(runStatusLabel('weird'), 'Weird');
    });
  });

  group('nodeKindLabel', () {
    const expected = {
      DagNodeKind.start: 'Start',
      DagNodeKind.watch: 'Watch',
      DagNodeKind.agent: 'Agent',
      DagNodeKind.script: 'Script',
      DagNodeKind.agentRouter: 'Agent router',
      DagNodeKind.hitl: 'Human input',
      DagNodeKind.fanOut: 'Fan-out',
      DagNodeKind.merge: 'Merge',
      DagNodeKind.pipeline: 'Sub-pipeline',
      DagNodeKind.review: 'Review',
    };

    for (final kind in DagNodeKind.values) {
      test('maps $kind (non-interactive)', () {
        expect(nodeKindLabel(kind), expected[kind]);
      });
    }

    test('agent is Interactive agent when interactive', () {
      expect(
        nodeKindLabel(DagNodeKind.agent, interactive: true),
        'Interactive agent',
      );
    });

    test('script is Interactive script when interactive', () {
      expect(
        nodeKindLabel(DagNodeKind.script, interactive: true),
        'Interactive script',
      );
    });

    test('non agent/script kinds ignore interactive', () {
      expect(
        nodeKindLabel(DagNodeKind.agentRouter, interactive: true),
        'Agent router',
      );
    });
  });

  group('countLabel', () {
    test('singular at 1', () {
      expect(countLabel(1, 'node'), '1 node');
    });

    test('plural at 0', () {
      expect(countLabel(0, 'node'), '0 nodes');
    });

    test('plural at 2', () {
      expect(countLabel(2, 'node'), '2 nodes');
    });

    test('honors an explicit irregular plural', () {
      expect(countLabel(2, 'incident', 'incidents'), '2 incidents');
      expect(countLabel(1, 'incident', 'incidents'), '1 incident');
    });
  });

  group('yesNo', () {
    test('true renders Yes', () {
      expect(yesNo(true), 'Yes');
    });

    test('false renders No', () {
      expect(yesNo(false), 'No');
    });
  });
}
