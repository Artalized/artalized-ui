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

import 'package:flutter/foundation.dart';

// REQ-PIPELINE-090 AC-006: the server's `runs.interactions` message -- the
// ordered per-turn timeline of one node invocation. Per-turn data is captured
// and classified server-side; the client only parses it.

enum TurnKind {
  humanPrompt('human_prompt'),
  toolRoundTrip('tool_round_trip');

  const TurnKind(this.wireName);

  final String wireName;

  static TurnKind? tryParse(Object? raw) {
    for (final kind in TurnKind.values) {
      if (kind.wireName == raw) {
        return kind;
      }
    }
    return null;
  }
}

@immutable
class NodeInteractionTurn {
  const NodeInteractionTurn({
    required this.turnIndex,
    required this.kind,
    required this.promptSource,
    required this.toolName,
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheWriteTokens,
    required this.cacheReadTokens,
  });

  final int turnIndex;
  final TurnKind kind;

  // `node_prompt` or `hitl_reply` for a human prompt; null for a tool turn.
  final String? promptSource;

  // The MCP fully-qualified tool name as emitted; null for a human prompt.
  final String? toolName;
  final int inputTokens;
  final int outputTokens;
  final int cacheWriteTokens;
  final int cacheReadTokens;

  // The tool's own name without the `mcp__<server>__` prefix, for labels.
  String get toolLabel {
    final name = toolName;
    if (name == null || name.isEmpty) {
      return 'tool';
    }
    if (name.startsWith('mcp__')) {
      final separator = name.indexOf('__', 5);
      if (separator != -1 && separator + 2 < name.length) {
        return name.substring(separator + 2);
      }
    }
    return name;
  }

  int get totalTokens =>
      inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens;

  static NodeInteractionTurn? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final kind = TurnKind.tryParse(json['turn_kind']);
    if (kind == null) {
      return null;
    }
    int count(String key) {
      final value = json[key];
      return value is num ? value.toInt() : 0;
    }

    final index = json['turn_index'];
    return NodeInteractionTurn(
      turnIndex: index is num ? index.toInt() : 0,
      kind: kind,
      promptSource: json['prompt_source'] as String?,
      toolName: json['tool_name'] as String?,
      inputTokens: count('input_tokens'),
      outputTokens: count('output_tokens'),
      cacheWriteTokens: count('cache_write_tokens'),
      cacheReadTokens: count('cache_read_tokens'),
    );
  }
}

@immutable
class NodeInteractions {
  const NodeInteractions({
    required this.runId,
    required this.nodeId,
    required this.attempt,
    required this.turns,
  });

  final String runId;
  final String nodeId;
  final int? attempt;
  final List<NodeInteractionTurn> turns;

  static NodeInteractions fromJson(Map<String, dynamic> json) {
    final raw = json['turns'];
    final attempt = json['attempt'];
    return NodeInteractions(
      runId: json['run_id'] as String? ?? '',
      nodeId: json['node_id'] as String? ?? '',
      attempt: attempt is num ? attempt.toInt() : null,
      turns: [
        if (raw is List)
          for (final entry in raw)
            ?NodeInteractionTurn.tryParse(entry),
      ],
    );
  }
}
