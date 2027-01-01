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

// REQ-UI-042/REQ-EXTENSION-026: compose and parse `when` gate expressions.
//
// This mirrors the authoritative engine grammar in
// `pipeline/artalized_pipeline/when_expr.py` so the editor only ever produces
// expressions the engine accepts:
//
//     <expr>    ::= <operand> <op> <literal>            # scalar comparison
//                 | <operand>                           # truthy check
//     <operand> ::= "config." <key>                      # a config key
//                 | "nodes." <node_id> "." <key>          # an upstream
//                                                         # node's typed
//                                                         # output
//                                                         # (REQ-EXTENSION-026)
//     <op>      ::= "==" | "!=" | ">" | "<" | ">=" | "<="
//     <literal> ::= <number> | <boolean> | <string>
//     <string>  ::= "'" ... "'" | '"' ... '"'           # quotes required
//     <boolean> ::= "true" | "false"
//     <key>     ::= [A-Za-z_][A-Za-z0-9_]*
//
// The editor never emits combinators (`&&`, `||`) and always quotes string
// literals, matching the engine's parser exactly.

// Which operand namespace a `when` expression addresses. [config] is the
// original REQ-PIPELINE-021 top-level config key; [nodes] is the
// REQ-EXTENSION-026 upstream-node-output namespace used both by
// deterministic per-edge conditions and by a `retry:` block's own `when`.
enum WhenNamespace { config, nodes }

// The JSON scalar kind of a config key, used to filter operators and pick the
// value input widget. Config values that are not scalars (object/array/null)
// are not gateable and are excluded from the key dropdown, so no `other` case
// is modelled here.
enum ConfigKeyType { boolean, number, string }

// The six comparison operators REQ-PIPELINE-021 accepts for string/number
// keys. Boolean keys never use these: the panel offers them an "is true" /
// "is false" polarity choice instead, composed by [composeBooleanWhen].
enum WhenOperator {
  equals('=='),
  notEquals('!='),
  greaterThan('>'),
  lessThan('<'),
  greaterOrEqual('>='),
  lessOrEqual('<=');

  const WhenOperator(this.symbol);

  final String symbol;

  static WhenOperator? fromSymbol(String symbol) {
    for (final op in WhenOperator.values) {
      if (op.symbol == symbol) return op;
    }
    return null;
  }
}

// A parsed `when` expression, used to re-hydrate the panel controls from a
// node that already carries a gate. [operator] and [literalToken] are null for
// a bare `config.<key>` truthy gate. [literalToken] is the raw literal exactly
// as it appeared in the expression (quotes included for strings).
class ParsedWhen {
  const ParsedWhen({
    required this.key,
    this.namespace = WhenNamespace.config,
    this.nodeId,
    this.operator,
    this.literalToken,
  });

  final WhenNamespace namespace;
  // Non-null only when [namespace] is [WhenNamespace.nodes]: the upstream
  // node id segment of `nodes.<node_id>.<key>`.
  final String? nodeId;
  final String key;
  final WhenOperator? operator;
  final String? literalToken;

  // The string literal with its surrounding quotes removed. Returns the token
  // verbatim when it is not a quoted string (number/boolean) or null.
  String? get unquotedLiteral {
    final token = literalToken;
    if (token == null || token.length < 2) return token;
    final first = token[0];
    final last = token[token.length - 1];
    final isQuoted = first == last && (first == "'" || first == '"');
    return isQuoted ? token.substring(1, token.length - 1) : token;
  }
}

final RegExp _configWhenPattern = RegExp(
  r'^\s*config\.([A-Za-z_][A-Za-z0-9_]*)\s*'
  r'(?:(==|!=|>=|<=|>|<)\s*(.+?))?\s*$',
);

// REQ-EXTENSION-026: `nodes.<node_id>.<key>` operand namespace, mirroring
// `when_expr.py`'s NAMESPACE_NODES grammar. `node_id` reuses the same
// identifier shape as `key`.
final RegExp _nodesWhenPattern = RegExp(
  r'^\s*nodes\.([A-Za-z_][A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)\s*'
  r'(?:(==|!=|>=|<=|>|<)\s*(.+?))?\s*$',
);

// Parse a raw `when` string into its parts, or null when it does not match the
// grammar (e.g. hand-edited free-form expression the panel cannot model). The
// caller falls back to leaving the section empty in that case. Tries the
// `config.` namespace first (unchanged precedent), then `nodes.`.
ParsedWhen? parseWhenExpression(String raw) {
  if (raw.contains('&&') || raw.contains('||')) return null;
  final configMatch = _configWhenPattern.firstMatch(raw);
  if (configMatch != null) {
    final key = configMatch.group(1)!;
    final opSymbol = configMatch.group(2);
    if (opSymbol == null) {
      return ParsedWhen(key: key);
    }
    final operator = WhenOperator.fromSymbol(opSymbol);
    if (operator == null) return null;
    return ParsedWhen(
      key: key,
      operator: operator,
      literalToken: configMatch.group(3)!.trim(),
    );
  }
  final nodesMatch = _nodesWhenPattern.firstMatch(raw);
  if (nodesMatch != null) {
    final nodeId = nodesMatch.group(1)!;
    final key = nodesMatch.group(2)!;
    final opSymbol = nodesMatch.group(3);
    if (opSymbol == null) {
      return ParsedWhen(key: key, namespace: WhenNamespace.nodes, nodeId: nodeId);
    }
    final operator = WhenOperator.fromSymbol(opSymbol);
    if (operator == null) return null;
    return ParsedWhen(
      key: key,
      namespace: WhenNamespace.nodes,
      nodeId: nodeId,
      operator: operator,
      literalToken: nodesMatch.group(4)!.trim(),
    );
  }
  return null;
}

// Compose the boolean-key gate from the selected polarity. [value] true yields
// the bare `config.<key>` truthy check ("is true"); false yields the
// `config.<key> == false` comparison ("is false"), a valid REQ-PIPELINE-021
// boolean form — so each operator entry names exactly the expression it saves.
String composeBooleanWhen(String key, {required bool value}) {
  return value ? 'config.$key' : 'config.$key == false';
}

// Compose a number-key gate. [literal] is the user-entered numeric text,
// emitted bare (unquoted) per the grammar.
String composeNumberWhen(String key, WhenOperator operator, String literal) {
  return 'config.$key ${operator.symbol} ${literal.trim()}';
}

// Compose a string-key gate. The literal is always quoted (the engine rejects
// unquoted strings). Double quotes are used unless the value itself contains a
// double quote, in which case single quotes are used — the engine's parser
// strips a single matching outer quote pair and does not support escapes.
String composeStringWhen(String key, WhenOperator operator, String literal) {
  final quote = literal.contains('"') ? "'" : '"';
  return 'config.$key ${operator.symbol} $quote$literal$quote';
}

// REQ-EXTENSION-026: `nodes.<node_id>.<key>` operand equivalents of the
// `config.` composers above -- same operator/literal rules, different
// operand prefix.
String composeBooleanNodesWhen(String nodeId, String key, {required bool value}) {
  return value ? 'nodes.$nodeId.$key' : 'nodes.$nodeId.$key == false';
}

String composeNumberNodesWhen(
  String nodeId,
  String key,
  WhenOperator operator,
  String literal,
) {
  return 'nodes.$nodeId.$key ${operator.symbol} ${literal.trim()}';
}

String composeStringNodesWhen(
  String nodeId,
  String key,
  WhenOperator operator,
  String literal,
) {
  final quote = literal.contains('"') ? "'" : '"';
  return 'nodes.$nodeId.$key ${operator.symbol} $quote$literal$quote';
}
