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

import '../integration_test/helpers/token_wire_fixtures.dart';

void main() {
  group('RunUsageLedger', () {
    test('parses the captured wire payload and round-trips it token-only', () {
      final ledger = RunUsageLedger.fromJson(runUsageWireFixture);

      expect(ledger.runId, 'run-seed-1');
      expect(ledger.invocations, hasLength(3));
      expect(ledger.invocations[1].cacheStatus, CacheStatus.miss);
      expect(ledger.invocations[1].totalTokens, 4 + 80 + 100);
      expect(ledger.toJson(), runUsageWireFixture);
      expect(ledger.toJson().toString(), isNot(contains('cost')));
    });

    test('toJson narrows to a subset without UI-only members', () {
      final ledger = RunUsageLedger.fromJson(runUsageWireFixture);
      final json = ledger.toJson(subset: [ledger.invocations.first]);

      expect((json['invocations'] as List), hasLength(1));
      expect(json['type'], 'run_usage');
    });

    test('drops malformed entries and defaults absent counts', () {
      final ledger = RunUsageLedger.fromJson({
        'run_id': 'r',
        'invocations': [
          'junk',
          {'node_id': 'a', 'cache_status': 'bogus'},
          {'node_id': 'b', 'cache_status': 'hit', 'served_model': null},
        ],
      });

      expect(ledger.invocations, hasLength(1));
      expect(ledger.invocations.single.servedModel, 'unknown');
      expect(ledger.invocations.single.totalTokens, 0);
      expect(ledger.invocations.single.attempt, 1);
    });

    test('an empty or absent invocations list yields an empty ledger', () {
      expect(RunUsageLedger.fromJson({'run_id': 'r'}).invocations, isEmpty);
    });
  });

  group('NodeInteractions', () {
    test('parses the captured wire payload', () {
      final interactions = NodeInteractions.fromJson(runInteractionsWireFixture);

      expect(interactions.nodeId, 'plan');
      expect(interactions.turns.first.promptSource, 'node_prompt');
      expect(interactions.turns.last.toolName, 'mcp__ws__read_file');
      expect(interactions.turns.last.toolLabel, 'read_file');
      expect(interactions.turns.last.cacheReadTokens, 9000);
    });

    test('toolLabel handles non-MCP, missing and malformed names', () {
      NodeInteractionTurn turn(String? tool) => NodeInteractionTurn(
            turnIndex: 0,
            kind: TurnKind.toolRoundTrip,
            promptSource: null,
            toolName: tool,
            inputTokens: 0,
            outputTokens: 0,
            cacheWriteTokens: 0,
            cacheReadTokens: 0,
          );
      expect(turn('Bash').toolLabel, 'Bash');
      expect(turn(null).toolLabel, 'tool');
      expect(turn('mcp__only').toolLabel, 'mcp__only');
    });

    test('an unknown turn kind is dropped and attempt may be null', () {
      final interactions = NodeInteractions.fromJson({
        'run_id': 'r',
        'node_id': 'n',
        'attempt': null,
        'turns': [
          {'turn_kind': 'weird'},
        ],
      });
      expect(interactions.turns, isEmpty);
      expect(interactions.attempt, isNull);
    });
  });
}
