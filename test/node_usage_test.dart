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
  group('NodeUsage.fromJson', () {
    test('parses a full usage object', () {
      final usage = NodeUsage.fromJson({
        'input_tokens': 100,
        'output_tokens': 50,
        'cache_creation_tokens': 10,
        'cache_read_tokens': 5,
        'thinking_tokens': 2,
        'reported_cost': 0.05,
      });
      expect(usage.inputTokens, 100);
      expect(usage.outputTokens, 50);
      expect(usage.cacheCreationTokens, 10);
      expect(usage.cacheReadTokens, 5);
      expect(usage.thinkingTokens, 2);
      expect(usage.reportedCost, 0.05);
      expect(usage.hasAnyFigure, isTrue);
    });

    test('a null usage object parses to empty, not zero', () {
      final usage = NodeUsage.fromJson(null);
      expect(usage.inputTokens, isNull);
      expect(usage.outputTokens, isNull);
      expect(usage.reportedCost, isNull);
      expect(usage.hasAnyFigure, isFalse);
    });

    test('an object with every member explicitly null parses to empty', () {
      final usage = NodeUsage.fromJson({
        'input_tokens': null,
        'output_tokens': null,
        'cache_creation_tokens': null,
        'cache_read_tokens': null,
        'thinking_tokens': null,
        'reported_cost': null,
      });
      expect(usage.hasAnyFigure, isFalse);
    });

    test('a partial object reports figures for present fields only', () {
      final usage = NodeUsage.fromJson({'input_tokens': 7});
      expect(usage.inputTokens, 7);
      expect(usage.outputTokens, isNull);
      expect(usage.hasAnyFigure, isTrue);
    });

    test('coerces an integer reported_cost to a double', () {
      final usage = NodeUsage.fromJson({'reported_cost': 1});
      expect(usage.reportedCost, 1.0);
    });
  });

  group('NodeUsage equality', () {
    test('two usages with the same fields are equal', () {
      const a = NodeUsage(inputTokens: 1, outputTokens: 2);
      const b = NodeUsage(inputTokens: 1, outputTokens: 2);
      expect(a, equals(b));
      expect(a.hashCode, b.hashCode);
    });
  });

  group('NodeInvocationUsage.fromJson', () {
    test('parses a full ledger row', () {
      final invocation = NodeInvocationUsage.fromJson({
        'attempt_number': 2,
        'invocation_kind': 'output_schema_retry',
        'outcome_status': 'success',
        'usage_reported': true,
        'usage': {
          'input_tokens': 10,
          'output_tokens': 5,
          'cache_creation_tokens': null,
          'cache_read_tokens': null,
          'thinking_tokens': null,
          'reported_cost': 0.01,
        },
        'served_model': 'claude-sonnet-5',
        'created_at': '2026-07-04T10:00:00Z',
      });
      expect(invocation.attemptNumber, 2);
      expect(invocation.invocationKind, 'output_schema_retry');
      expect(invocation.outcomeStatus, 'success');
      expect(invocation.usageReported, isTrue);
      expect(invocation.usage.inputTokens, 10);
      expect(invocation.servedModel, 'claude-sonnet-5');
      expect(invocation.createdAt, '2026-07-04T10:00:00Z');
    });

    test('usage_reported false distinguishes absence from a measured zero',
        () {
      final invocation = NodeInvocationUsage.fromJson({
        'attempt_number': 1,
        'invocation_kind': 'watchdog_recovery',
        'outcome_status': 'error',
        'usage_reported': false,
      });
      expect(invocation.usageReported, isFalse);
      expect(invocation.usage.hasAnyFigure, isFalse);
      expect(invocation.servedModel, isNull);
    });
  });

  group('parseNodeInvocations', () {
    test('parses a list of ledger rows, preserving order', () {
      final invocations = parseNodeInvocations([
        {
          'attempt_number': 1,
          'invocation_kind': 'agent_node',
          'outcome_status': 'error',
          'usage_reported': true,
        },
        {
          'attempt_number': 1,
          'invocation_kind': 'watchdog_recovery',
          'outcome_status': 'success',
          'usage_reported': true,
        },
      ]);
      expect(invocations, hasLength(2));
      expect(invocations[0].invocationKind, 'agent_node');
      expect(invocations[1].invocationKind, 'watchdog_recovery');
    });

    test('a missing or malformed list parses to empty, not throwing', () {
      expect(parseNodeInvocations(null), isEmpty);
      expect(parseNodeInvocations('not a list'), isEmpty);
    });
  });
}
