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

// REQ-PIPELINE-111: wire parsing of `prefix_composition` on the node-history
// execution message. A missing figure stays null, never 0.

Map<String, dynamic> _detail({Object? composition}) => {
      'node_run_id': 'nr-1',
      'run_id': 'run-1',
      'status': 'completed',
      'turns': [
        {'turn_index': 0, 'tool_name': 'Read', 'output_tokens': 5},
      ],
      'prefix_composition': ?composition,
    };

void main() {
  test('parses a full prefix composition', () {
    final detail = NodeExecutionDetail.fromJson(
      _detail(
        composition: {
          'attempt_number': 2,
          'source': 'claude_code.init',
          'total_tokens': 41234,
          'assistant_base_tokens': 100,
          'mcp_tool_schema_tokens': 200,
          'instruction_file_tokens': 3120,
          'listing_tokens': 410,
          'node_prompt_tokens': 655,
          'unattributed_tokens': 36749,
          'derivation': {'total': 'measured:turn0.input+cache_write+cache_read'},
        },
      ),
    );

    final composition = detail.prefixComposition!;
    expect(composition.attemptNumber, 2);
    expect(composition.source, 'claude_code.init');
    expect(composition.totalTokens, 41234);
    expect(composition.assistantBaseTokens, 100);
    expect(composition.mcpToolSchemaTokens, 200);
    expect(composition.instructionFileTokens, 3120);
    expect(composition.listingTokens, 410);
    expect(composition.nodePromptTokens, 655);
    expect(composition.unattributedTokens, 36749);
    expect(
      composition.derivation['total'],
      'measured:turn0.input+cache_write+cache_read',
    );
    expect(detail.turns.single.source, 'Read');
  });

  test('parses per-source instruction attribution, null when absent', () {
    final composition = NodePrefixComposition.fromJson({
      'instruction_file_tokens': 30,
      'instruction_sources': [
        {
          'source': 'preset:project_memory',
          'level': 'workspace',
          'tokens': 30,
          'files': [
            {
              'path': 'CLAUDE.md',
              'tokens': 30,
              'note': 'managed_block_excluded',
              'attributed_to': null,
            },
          ],
          'skipped': [
            {
              'path': '.claude/rules/escape.md',
              'reason': 'resolves_outside_workspace',
            },
          ],
        },
        {
          'source': 'file:CLAUDE.md',
          'level': 'node',
          'tokens': 0,
          'files': [
            {
              'path': 'CLAUDE.md',
              'tokens': 0,
              'note': null,
              'attributed_to': 'preset:project_memory',
            },
          ],
          'skipped': [],
        },
      ],
    });

    final sources = composition.instructionSources!;
    expect(sources.map((source) => source.source), [
      'preset:project_memory',
      'file:CLAUDE.md',
    ]);
    expect(sources.first.level, 'workspace');
    expect(sources.first.tokens, 30);
    expect(sources.first.files.single.note, 'managed_block_excluded');
    expect(
      sources.first.skipped.single['reason'],
      'resolves_outside_workspace',
    );
    expect(sources.last.files.single.attributedTo, 'preset:project_memory');
    expect(
      sources.fold<int>(0, (sum, source) => sum + (source.tokens ?? 0)),
      composition.instructionFileTokens,
    );
    expect(
      NodePrefixComposition.fromJson({'total_tokens': 1}).instructionSources,
      isNull,
    );
  });

  test('a missing or null prefix_composition parses to null', () {
    expect(NodeExecutionDetail.fromJson(_detail()).prefixComposition, isNull);
    expect(
      NodeExecutionDetail.fromJson({..._detail(), 'prefix_composition': null})
          .prefixComposition,
      isNull,
    );
  });

  test('null components stay null and a non-map derivation is tolerated', () {
    final composition = NodePrefixComposition.fromJson({
      'total_tokens': 10,
      'assistant_base_tokens': null,
      'derivation': 'legacy-string',
    });

    expect(composition.totalTokens, 10);
    expect(composition.assistantBaseTokens, isNull);
    expect(composition.mcpToolSchemaTokens, isNull);
    expect(composition.derivation, isEmpty);
  });

  // REQ-PIPELINE-119: a sub-agent turn carries its marker; a main-agent turn
  // (and a server that predates the marker) carries none.
  test('parses the sub-agent marker of a turn and leaves main turns unmarked', () {
    final detail = NodeExecutionDetail.fromJson({
      'node_run_id': 'nr-1',
      'run_id': 'run-1',
      'status': 'completed',
      'turns': [
        {'turn_index': 0, 'tool_name': 'Agent', 'sub_agent': null},
        {'turn_index': 1, 'tool_name': 'Read'},
        {
          'turn_index': 0,
          'output_tokens': 54,
          'sub_agent': {
            'tool_use_id': 'toolu_1',
            'type': 'general-purpose',
            'parent_turn_index': 0,
          },
        },
      ],
    });

    expect(detail.turns[0].isSubAgent, isFalse);
    expect(detail.turns[1].isSubAgent, isFalse);
    final sub = detail.turns[2];
    expect(sub.isSubAgent, isTrue);
    expect(sub.subAgentToolUseId, 'toolu_1');
    expect(sub.subAgentType, 'general-purpose');
    expect(sub.subAgentParentTurnIndex, 0);
  });
}
