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

import '../models/node_interaction_turn.dart';
import '../models/run_usage_ledger.dart';

// REQ-PIPELINE-090 (Demo Is the Living Reference): the offline demo's
// token-economics fixtures. They are written in the exact wire shape of the
// server's `runs.usage` / `runs.interactions` replies and go through the same
// `fromJson` parsers the live client uses, so the demo cannot show a shape the
// server does not send. The ledger covers every state the views draw: two
// models, a cold start, a cache miss, retried nodes and cache hits.
const _demoUsageWire = <String, dynamic>{
  'type': 'run_usage',
  'run_id': 'demo-run-12345678',
  'invocations': [
    {
      'node_id': 'narrate',
      'attempt': 1,
      'served_model': 'claude-sonnet-5',
      'input_tokens': 12,
      'output_tokens': 640,
      'cache_write_tokens': 11800,
      'cache_read_tokens': 0,
      'cache_status': 'cold_start_expected',
    },
    {
      'node_id': 'concierge',
      'attempt': 1,
      'served_model': 'claude-haiku-5',
      'input_tokens': 8,
      'output_tokens': 310,
      'cache_write_tokens': 3200,
      'cache_read_tokens': 0,
      'cache_status': 'miss',
    },
    {
      'node_id': 'narrate',
      'attempt': 2,
      'served_model': 'claude-sonnet-5',
      'input_tokens': 9,
      'output_tokens': 420,
      'cache_write_tokens': 640,
      'cache_read_tokens': 11800,
      'cache_status': 'hit',
    },
    {
      'node_id': 'concierge',
      'attempt': 2,
      'served_model': 'claude-haiku-5',
      'input_tokens': 6,
      'output_tokens': 210,
      'cache_write_tokens': 150,
      'cache_read_tokens': 3200,
      'cache_status': 'hit',
    },
  ],
};

const _demoInteractionsWire = <String, Map<String, dynamic>>{
  'narrate': {
    'type': 'run_interactions',
    'run_id': 'demo-run-12345678',
    'node_id': 'narrate',
    'attempt': 2,
    'turns': [
      {
        'turn_index': 0,
        'turn_kind': 'human_prompt',
        'prompt_source': 'node_prompt',
        'tool_name': null,
        'cache_read_tokens': 0,
        'cache_write_tokens': 640,
        'input_tokens': 4,
        'output_tokens': 90,
        'sub_agent': null,
      },
      {
        'turn_index': 1,
        'turn_kind': 'tool_round_trip',
        'prompt_source': null,
        'tool_name': 'Read',
        'cache_read_tokens': 11800,
        'cache_write_tokens': 0,
        'input_tokens': 2,
        'output_tokens': 180,
        'sub_agent': null,
      },
      {
        'turn_index': 2,
        'turn_kind': 'tool_round_trip',
        'prompt_source': null,
        'tool_name': 'mcp__artalized__write_output',
        'cache_read_tokens': 11800,
        'cache_write_tokens': 0,
        'input_tokens': 3,
        'output_tokens': 150,
        'sub_agent': null,
      },
    ],
  },
  'concierge': {
    'type': 'run_interactions',
    'run_id': 'demo-run-12345678',
    'node_id': 'concierge',
    'attempt': 2,
    'turns': [
      {
        'turn_index': 0,
        'turn_kind': 'human_prompt',
        'prompt_source': 'node_prompt',
        'tool_name': null,
        'cache_read_tokens': 3200,
        'cache_write_tokens': 90,
        'input_tokens': 3,
        'output_tokens': 70,
        'sub_agent': null,
      },
      {
        'turn_index': 1,
        'turn_kind': 'human_prompt',
        'prompt_source': 'hitl_reply',
        'tool_name': null,
        'cache_read_tokens': 3200,
        'cache_write_tokens': 60,
        'input_tokens': 3,
        'output_tokens': 140,
        'sub_agent': null,
      },
    ],
  },
};

RunUsageLedger demoRunUsageLedger() => RunUsageLedger.fromJson(_demoUsageWire);

NodeInteractions demoNodeInteractions(String nodeId, String runId) =>
    NodeInteractions.fromJson(
      _demoInteractionsWire[nodeId] ??
          {'run_id': runId, 'node_id': nodeId, 'attempt': null, 'turns': const []},
    );
