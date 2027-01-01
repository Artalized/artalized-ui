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

// REQ-PIPELINE-090: the server's `runs.usage` message -- one token-only entry
// per node invocation, in execution order. Parsed here and never derived in
// the client (the cache status in particular is the server's verdict). The
// message carries no cost field by design; [RunUsageLedger.toJson] re-emits
// exactly the wire members so an export contains no UI-only artefacts.

enum CacheStatus {
  hit('hit'),
  miss('miss'),
  coldStartExpected('cold_start_expected');

  const CacheStatus(this.wireName);

  final String wireName;

  static CacheStatus? tryParse(Object? raw) {
    for (final status in CacheStatus.values) {
      if (status.wireName == raw) {
        return status;
      }
    }
    return null;
  }
}

@immutable
class RunUsageInvocation {
  const RunUsageInvocation({
    required this.nodeId,
    required this.attempt,
    required this.servedModel,
    required this.inputTokens,
    required this.outputTokens,
    required this.cacheWriteTokens,
    required this.cacheReadTokens,
    required this.cacheStatus,
    this.itemKey,
  });

  final String nodeId;
  // REQ-BUG-021: the fan-out branch the invocation belonged to (`by_language/1`);
  // null for a node outside any fan-out branch.
  final String? itemKey;
  final int attempt;
  final String servedModel;
  final int inputTokens;
  final int outputTokens;
  final int cacheWriteTokens;
  final int cacheReadTokens;
  final CacheStatus cacheStatus;

  // Every token on the request side of the call: the uncached remainder
  // ([inputTokens]) plus what was written to and read from the cache. The
  // wire's `input_tokens` alone reads as implausibly small on a cached call.
  int get inputSideTokens => inputTokens + cacheWriteTokens + cacheReadTokens;

  int get totalTokens =>
      inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens;

  // An invocation missing its node id or carrying an unknown cache status is
  // dropped rather than guessed at; absent token counts read as zero.
  static RunUsageInvocation? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final nodeId = json['node_id'];
    final status = CacheStatus.tryParse(json['cache_status']);
    if (nodeId is! String || status == null) {
      return null;
    }
    int count(String key) {
      final value = json[key];
      return value is num ? value.toInt() : 0;
    }

    final model = json['served_model'];
    final attempt = json['attempt'];
    final itemKey = json['item_key'];
    return RunUsageInvocation(
      nodeId: nodeId,
      itemKey: itemKey is String && itemKey.isNotEmpty ? itemKey : null,
      attempt: attempt is num ? attempt.toInt() : 1,
      servedModel: model is String && model.isNotEmpty ? model : 'unknown',
      inputTokens: count('input_tokens'),
      outputTokens: count('output_tokens'),
      cacheWriteTokens: count('cache_write_tokens'),
      cacheReadTokens: count('cache_read_tokens'),
      cacheStatus: status,
    );
  }

  Map<String, dynamic> toJson() => {
        'node_id': nodeId,
        'item_key': itemKey,
        'attempt': attempt,
        'served_model': servedModel,
        'input_tokens': inputTokens,
        'output_tokens': outputTokens,
        'cache_write_tokens': cacheWriteTokens,
        'cache_read_tokens': cacheReadTokens,
        'cache_status': cacheStatus.wireName,
      };
}

@immutable
class RunUsageLedger {
  const RunUsageLedger({required this.runId, required this.invocations});

  final String runId;
  final List<RunUsageInvocation> invocations;

  static RunUsageLedger fromJson(Map<String, dynamic> json) {
    final raw = json['invocations'];
    return RunUsageLedger(
      runId: json['run_id'] as String? ?? '',
      invocations: [
        if (raw is List)
          for (final entry in raw)
            ?RunUsageInvocation.tryParse(entry),
      ],
    );
  }

  // The `runs.usage` message shape, optionally narrowed to [subset] (the
  // current filter), for the Export JSON action.
  Map<String, dynamic> toJson({List<RunUsageInvocation>? subset}) => {
        'type': 'run_usage',
        'run_id': runId,
        'invocations': [
          for (final invocation in subset ?? invocations) invocation.toJson(),
        ],
      };
}
