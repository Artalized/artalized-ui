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

import 'package:flutter_test/flutter_test.dart';
import 'package:artalized_ui/src/editor/when_expression.dart';

void main() {
  group('compose', () {
    test('boolean truthy yields bare config.<key>', () {
      expect(composeBooleanWhen('enabled', value: true), 'config.enabled');
    });

    test('boolean false yields == false comparison', () {
      expect(
        composeBooleanWhen('enabled', value: false),
        'config.enabled == false',
      );
    });

    test('number comparison is emitted unquoted', () {
      expect(
        composeNumberWhen('threshold', WhenOperator.greaterThan, '5'),
        'config.threshold > 5',
      );
    });

    test('string comparison is double-quoted', () {
      expect(
        composeStringWhen('mode', WhenOperator.equals, 'fast'),
        'config.mode == "fast"',
      );
    });

    test('string containing a double quote falls back to single quotes', () {
      expect(
        composeStringWhen('label', WhenOperator.equals, 'a"b'),
        "config.label == 'a\"b'",
      );
    });

    test('every operator symbol round-trips through fromSymbol', () {
      for (final op in WhenOperator.values) {
        expect(WhenOperator.fromSymbol(op.symbol), op);
      }
    });
  });

  group('parse', () {
    test('bare truthy expression has no operator', () {
      final parsed = parseWhenExpression('config.enabled');
      expect(parsed, isNotNull);
      expect(parsed!.key, 'enabled');
      expect(parsed.operator, isNull);
      expect(parsed.literalToken, isNull);
    });

    test('number comparison parses key, operator, literal', () {
      final parsed = parseWhenExpression('config.threshold > 5');
      expect(parsed!.key, 'threshold');
      expect(parsed.operator, WhenOperator.greaterThan);
      expect(parsed.literalToken, '5');
      expect(parsed.unquotedLiteral, '5');
    });

    test('string comparison unquotes the literal', () {
      final parsed = parseWhenExpression('config.mode == "fast"');
      expect(parsed!.key, 'mode');
      expect(parsed.operator, WhenOperator.equals);
      expect(parsed.literalToken, '"fast"');
      expect(parsed.unquotedLiteral, 'fast');
    });

    test('single-quoted string is unquoted too', () {
      final parsed = parseWhenExpression("config.mode == 'slow'");
      expect(parsed!.unquotedLiteral, 'slow');
    });

    test('two-character operators win over single-character prefixes', () {
      expect(parseWhenExpression('config.n >= 5')!.operator,
          WhenOperator.greaterOrEqual);
      expect(parseWhenExpression('config.n <= 5')!.operator,
          WhenOperator.lessOrEqual);
      expect(parseWhenExpression('config.n != 5')!.operator,
          WhenOperator.notEquals);
    });

    test('combinators are rejected', () {
      expect(parseWhenExpression('config.a && config.b'), isNull);
      expect(parseWhenExpression('config.a || config.b'), isNull);
    });

    test('non-config expression is rejected', () {
      expect(parseWhenExpression('foo.bar == 1'), isNull);
      expect(parseWhenExpression('random text'), isNull);
    });

    test('compose then parse round-trips a boolean-false gate', () {
      final composed = composeBooleanWhen('flag', value: false);
      final parsed = parseWhenExpression(composed)!;
      expect(parsed.key, 'flag');
      expect(parsed.operator, WhenOperator.equals);
      expect(parsed.unquotedLiteral, 'false');
    });
  });

  // REQ-EXTENSION-026: the nodes.<node_id>.<key> operand namespace.
  group('nodes namespace', () {
    test('bare truthy gate parses node id and key', () {
      final parsed = parseWhenExpression('nodes.decide.status')!;
      expect(parsed.namespace, WhenNamespace.nodes);
      expect(parsed.nodeId, 'decide');
      expect(parsed.key, 'status');
      expect(parsed.operator, isNull);
    });

    test('comparison form parses operator and literal', () {
      final parsed =
          parseWhenExpression('nodes.decide.status == "failure"')!;
      expect(parsed.namespace, WhenNamespace.nodes);
      expect(parsed.nodeId, 'decide');
      expect(parsed.key, 'status');
      expect(parsed.operator, WhenOperator.equals);
      expect(parsed.unquotedLiteral, 'failure');
    });

    test('compose then parse round-trips a string comparison', () {
      final composed = composeStringNodesWhen(
          'decide', 'status', WhenOperator.equals, 'failure');
      expect(composed, 'nodes.decide.status == "failure"');
      final parsed = parseWhenExpression(composed)!;
      expect(parsed.namespace, WhenNamespace.nodes);
      expect(parsed.nodeId, 'decide');
      expect(parsed.unquotedLiteral, 'failure');
    });

    test('compose then parse round-trips a number comparison', () {
      final composed = composeNumberNodesWhen(
          'decide', 'score', WhenOperator.greaterThan, '5');
      expect(composed, 'nodes.decide.score > 5');
      final parsed = parseWhenExpression(composed)!;
      expect(parsed.namespace, WhenNamespace.nodes);
      expect(parsed.key, 'score');
    });

    test('compose then parse round-trips a boolean gate', () {
      final composed =
          composeBooleanNodesWhen('decide', 'ok', value: false);
      expect(composed, 'nodes.decide.ok == false');
      final parsed = parseWhenExpression(composed)!;
      expect(parsed.namespace, WhenNamespace.nodes);
      expect(parsed.unquotedLiteral, 'false');
    });

    test('config namespace is tried first and still parses', () {
      final parsed = parseWhenExpression('config.mode == "fast"')!;
      expect(parsed.namespace, WhenNamespace.config);
    });
  });
}
