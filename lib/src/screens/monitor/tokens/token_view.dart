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

import '../../../models/run_usage_ledger.dart';
import '../../../theme/token_palette.dart';

// REQ-PIPELINE-090 AC-003 / AC-004: the pure derivation behind the Tokens tab
// -- filters, sort, stat-tile figures and the per-model totals. Everything
// shown is computed from the server's `runs.usage` message; nothing here
// invents a figure the wire does not carry.
enum TokenSort {
  executionOrder('Execution order'),
  groupByModel('Group by model'),
  mostTokensFirst('Most tokens first');

  const TokenSort(this.label);

  final String label;
}

class ModelTotals {
  const ModelTotals({
    required this.model,
    required this.hue,
    required this.tokens,
  });

  final String model;
  final ModelHue hue;
  final int tokens;
}

class TokenView {
  TokenView(this.ledger)
    : models = _firstSeen(ledger.invocations.map((i) => i.servedModel)),
      nodeIds = _firstSeen(ledger.invocations.map((i) => i.nodeId));

  final RunUsageLedger ledger;

  // First-seen order over the whole ledger, so a model keeps its hue while a
  // filter narrows what is drawn.
  final List<String> models;
  final List<String> nodeIds;

  static List<String> _firstSeen(Iterable<String> values) {
    final seen = <String>[];
    for (final value in values) {
      if (!seen.contains(value)) {
        seen.add(value);
      }
    }
    return List.unmodifiable(seen);
  }

  ModelHue hueFor(String model) {
    final index = models.indexOf(model);
    return TokenPalette.forModelIndex(index < 0 ? 0 : index);
  }

  // Null means "all". Always in execution order.
  List<RunUsageInvocation> filtered({String? nodeId, String? model}) => [
    for (final invocation in ledger.invocations)
      if ((nodeId == null || invocation.nodeId == nodeId) &&
          (model == null || invocation.servedModel == model))
        invocation,
  ];

  // The chart's ordering. Dart's List.sort is not stable, so every sort ties
  // back to the execution index explicitly (AC-004: stable within a model).
  List<RunUsageInvocation> sorted(
    List<RunUsageInvocation> invocations,
    TokenSort sort,
  ) {
    final indexed = [
      for (var i = 0; i < invocations.length; i++) (i, invocations[i]),
    ];
    switch (sort) {
      case TokenSort.executionOrder:
        break;
      case TokenSort.groupByModel:
        indexed.sort((a, b) {
          final byModel = models
              .indexOf(a.$2.servedModel)
              .compareTo(models.indexOf(b.$2.servedModel));
          return byModel != 0 ? byModel : a.$1.compareTo(b.$1);
        });
      case TokenSort.mostTokensFirst:
        indexed.sort((a, b) {
          final byTokens = b.$2.totalTokens.compareTo(a.$2.totalTokens);
          return byTokens != 0 ? byTokens : a.$1.compareTo(b.$1);
        });
    }
    return [for (final entry in indexed) entry.$2];
  }

  static int runTokens(List<RunUsageInvocation> invocations) =>
      invocations.fold(0, (sum, i) => sum + i.totalTokens);

  // cache-read / all input-side tokens (input + cache-write + cache-read);
  // null when no input-side token was reported.
  static double? cacheHitRate(List<RunUsageInvocation> invocations) {
    var read = 0;
    var inputSide = 0;
    for (final invocation in invocations) {
      read += invocation.cacheReadTokens;
      inputSide += invocation.inputSideTokens;
    }
    return inputSide == 0 ? null : read / inputSide;
  }

  static int cacheWriteTokens(List<RunUsageInvocation> invocations) =>
      invocations.fold(0, (sum, i) => sum + i.cacheWriteTokens);

  // Cache-write tokens spent by invocations the server flagged as misses.
  static int missCacheWriteTokens(List<RunUsageInvocation> invocations) =>
      invocations
          .where((i) => i.cacheStatus == CacheStatus.miss)
          .fold(0, (sum, i) => sum + i.cacheWriteTokens);

  static int missCount(List<RunUsageInvocation> invocations) =>
      invocations.where((i) => i.cacheStatus == CacheStatus.miss).length;

  List<ModelTotals> modelTotals(List<RunUsageInvocation> invocations) => [
    for (final model in models)
      if (invocations.any((i) => i.servedModel == model))
        ModelTotals(
          model: model,
          hue: hueFor(model),
          tokens: runTokens(
            invocations.where((i) => i.servedModel == model).toList(),
          ),
        ),
  ];
}
