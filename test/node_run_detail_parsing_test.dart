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
  group('NodeRunDetail.fromJson', () {
    test('parses timeline and resolved inputs', () {
      final detail = NodeRunDetail.fromJson({
        'status': 'completed',
        'start_timestamp': '2026-07-04T10:00:00Z',
        'end_timestamp': '2026-07-04T10:00:03Z',
        'resolved_inputs': {'goal': 'ship it', 'count': '3'},
      });
      expect(detail.status, 'completed');
      expect(detail.startedAt, '2026-07-04T10:00:00Z');
      expect(detail.endedAt, '2026-07-04T10:00:03Z');
      expect(detail.resolvedInputs, {'goal': 'ship it', 'count': '3'});
    });

    test('not-started node has no start timestamp and empty inputs', () {
      final detail = NodeRunDetail.fromJson({'status': 'idle'});
      expect(detail.startedAt, isNull);
      expect(detail.endedAt, isNull);
      expect(detail.resolvedInputs, isEmpty);
    });

    test('running node has a start timestamp but no end timestamp', () {
      final start = DateTime.now().toUtc().subtract(const Duration(seconds: 5));
      final detail = NodeRunDetail.fromJson({
        'status': 'running',
        'start_timestamp': start.toIso8601String(),
      });
      expect(detail.status, 'running');
      expect(detail.startedAt, isNotNull);
      expect(detail.endedAt, isNull);
    });

    test('coerces non-string resolved input values to strings', () {
      final detail = NodeRunDetail.fromJson({
        'status': 'completed',
        'resolved_inputs': {'n': 42, 'flag': true},
      });
      expect(detail.resolvedInputs['n'], '42');
      expect(detail.resolvedInputs['flag'], 'true');
    });

    // REQ-PIPELINE-076: usage + served model are attached to the same
    // node_run entry as everything else this factory parses.
    test('parses usage and served_model', () {
      final detail = NodeRunDetail.fromJson({
        'status': 'completed',
        'usage': {
          'input_tokens': 100,
          'output_tokens': 50,
          'cache_creation_tokens': null,
          'cache_read_tokens': null,
          'thinking_tokens': null,
          'reported_cost': 0.05,
        },
        'served_model': 'claude-sonnet-5',
      });
      expect(detail.usage.inputTokens, 100);
      expect(detail.usage.outputTokens, 50);
      expect(detail.usage.reportedCost, 0.05);
      expect(detail.servedModel, 'claude-sonnet-5');
    });

    test('a node run with no usage object parses to empty usage, not zero',
        () {
      final detail = NodeRunDetail.fromJson({'status': 'completed'});
      expect(detail.usage.hasAnyFigure, isFalse);
      expect(detail.servedModel, isNull);
    });

    // REQ-PIPELINE-082 AC-004: invocation count/list are attached to the
    // same node_run entry as everything else this factory parses.
    test('parses invocation_count and invocations', () {
      final detail = NodeRunDetail.fromJson({
        'status': 'completed',
        'invocation_count': 2,
        'invocations': [
          {
            'attempt_number': 1,
            'invocation_kind': 'agent_node',
            'outcome_status': 'error',
            'usage_reported': true,
          },
          {
            'attempt_number': 1,
            'invocation_kind': 'review_reject_rerun',
            'outcome_status': 'success',
            'usage_reported': true,
          },
        ],
      });
      expect(detail.invocationCount, 2);
      expect(detail.invocations, hasLength(2));
      expect(detail.invocations[1].invocationKind, 'review_reject_rerun');
    });

    test('a node run with no invocations array parses to an empty list', () {
      final detail = NodeRunDetail.fromJson({'status': 'completed'});
      expect(detail.invocationCount, isNull);
      expect(detail.invocations, isEmpty);
    });
  });

  group('parseRunUsageTotal', () {
    test('sums come from the server verbatim', () {
      final total = parseRunUsageTotal({
        'usage_total': {
          'input_tokens': 110,
          'output_tokens': 55,
          'cache_creation_tokens': null,
          'cache_read_tokens': null,
          'thinking_tokens': null,
          'reported_cost': 0.06,
        },
      });
      expect(total, isNotNull);
      expect(total!.inputTokens, 110);
      expect(total.reportedCost, 0.06);
    });

    test('null usage_total (nothing reported) parses to null, not empty', () {
      final total = parseRunUsageTotal({'usage_total': null});
      expect(total, isNull);
    });

    test('a payload predating the field parses to null', () {
      expect(parseRunUsageTotal({}), isNull);
    });
  });

  group('parseNodeRunDetails', () {
    test('keys entries by both short_id and node_id', () {
      final details = parseNodeRunDetails({
        'node_runs': [
          {
            'id': 'nr-1',
            'node_id': 'uuid-abc',
            'short_id': 'plan',
            'status': 'completed',
            'start_timestamp': '2026-07-04T10:00:00Z',
            'end_timestamp': '2026-07-04T10:00:01Z',
            'resolved_inputs': {'goal': 'x'},
          },
        ],
      });
      expect(details['plan']!.resolvedInputs, {'goal': 'x'});
      expect(details['uuid-abc']!.status, 'completed');
    });

    test('returns empty map when node_runs is absent', () {
      expect(parseNodeRunDetails({}), isEmpty);
    });

    test(
        'a subpipeline node run does not overwrite the parent node it collides '
        'with (bug-015)', () {
      // `runs.get` deliberately returns subpipeline node runs too (AC-008) and
      // tags every row with its `variable_scope` (AC-010). The list is ordered
      // by start_timestamp and a sub-run starts later, so without the
      // discriminator the sub-run's timeline and Resolved Inputs render under
      // the PARENT node of the same id.
      final details = parseNodeRunDetails({
        'id': 'run-1',
        'node_runs': [
          {
            'id': 'nr-parent',
            'node_id': 'check',
            'status': 'completed',
            'start_timestamp': '2026-07-04T10:00:00Z',
            'variable_scope': 'run-1',
            'resolved_inputs': {'target': 'parent'},
          },
          {
            'id': 'nr-sub',
            'node_id': 'check',
            'status': 'failed',
            'start_timestamp': '2026-07-04T10:00:05Z',
            'variable_scope': 'run-1/sub',
            'resolved_inputs': {'target': 'sub'},
          },
        ],
      });
      expect(details['check']!.status, 'completed');
      expect(details['check']!.resolvedInputs, {'target': 'parent'});
    });

    test('a legacy node run with no variable_scope still parses', () {
      // Rows predating the column read as the invoking pipeline's own node —
      // the pre-discriminator behaviour — so a legacy run still renders.
      final details = parseNodeRunDetails({
        'id': 'run-1',
        'node_runs': [
          {'id': 'nr-old', 'node_id': 'build', 'status': 'completed'},
        ],
      });
      expect(details['build']!.status, 'completed');
    });

    test('parses without a run id when the payload omits it', () {
      // Defensive: an `id`-less payload cannot classify, so nothing is dropped.
      final details = parseNodeRunDetails({
        'node_runs': [
          {
            'id': 'nr-1',
            'node_id': 'plan',
            'status': 'completed',
            'variable_scope': 'run-1/sub',
          },
        ],
      });
      expect(details['plan']!.status, 'completed');
    });
  });

  group('belongsToRunScope', () {
    test('bare run id belongs, qualified scope does not', () {
      expect(belongsToRunScope('run-1', 'run-1'), isTrue);
      expect(belongsToRunScope('run-1/sub', 'run-1'), isFalse);
      expect(belongsToRunScope('run-1/sub/deeper', 'run-1'), isFalse);
    });

    test('absent or empty scope reads as the invoking pipeline own node', () {
      expect(belongsToRunScope(null, 'run-1'), isTrue);
      expect(belongsToRunScope('', 'run-1'), isTrue);
    });
  });
}
