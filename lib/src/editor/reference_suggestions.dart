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

import '../models/editor_pipeline.dart';

// REQ-UI-067: pure model + builder for the shared reference-autocomplete
// component. Kept file-local and widget-free so the suggestion semantics
// (AC-002, AC-004) are testable without pumping a widget; the widget
// (`ReferenceAutocompleteField`, Task 03) is a thin presentation layer over
// this file.

// How a picked [ReferenceSuggestion] is written back into the field's
// controller text.
enum ReferenceInsertionMode {
  // Replaces the field's entire value and writes the field's native form
  // (e.g. the Input field's bare `<node-id>.<channel>` storage form) rather
  // than the wrapped `${...}` token the suggestion list renders.
  wholeField,

  // Replaces only the partial `${...}` token under the caret and writes the
  // full wrapped `${nodes.<id>.<channel>}` / `${pipeline.<name>}` token.
  inlineToken,
}

// What a [ReferenceSuggestion] refers to.
enum ReferenceKind { nodeOutput, pipelineVariable }

// One selectable entry in the reference-autocomplete suggestion list.
class ReferenceSuggestion {
  const ReferenceSuggestion({
    required this.kind,
    this.nodeId,
    this.channel,
    this.variableName,
    this.nodeDisplayName,
  });

  final ReferenceKind kind;
  // The node's `mapKey` short id (never the internal uuid) — the
  // REQ-UI-028 convention for every user-visible reference string. Null for
  // a [ReferenceKind.pipelineVariable] suggestion.
  final String? nodeId;
  // Null for a [ReferenceKind.pipelineVariable] suggestion.
  final String? channel;
  // Null for a [ReferenceKind.nodeOutput] suggestion.
  final String? variableName;
  // The node's `EditorNode.displayName` (its `name`, falling back to
  // `mapKey`) — presentation metadata only, shown by the widget (Task 03) as
  // a secondary line so a user who knows a renamed node by its label can
  // still find it. Deliberately excluded from `==`/`hashCode` below: it is
  // derived, display-only data, not part of what identifies a suggestion.
  // Null for a [ReferenceKind.pipelineVariable] suggestion.
  final String? nodeDisplayName;

  // What the suggestion list renders (AC-002) and what `inlineToken` mode
  // inserts.
  String get display => kind == ReferenceKind.nodeOutput
      ? '\${nodes.$nodeId.$channel}'
      : '\${pipeline.$variableName}';

  // What `wholeField` mode inserts into the Input field: the field's native
  // storage form. A node reference is unwrapped (`<node-id>.<channel>`) so
  // it does not collide with the field's own `${nodes....}` serialization
  // wrap; a pipeline-variable reference has no unwrapped form on that field
  // so it stays fully wrapped.
  String get bareForm =>
      kind == ReferenceKind.nodeOutput ? '$nodeId.$channel' : display;

  @override
  bool operator ==(Object other) =>
      other is ReferenceSuggestion &&
      other.kind == kind &&
      other.nodeId == nodeId &&
      other.channel == channel &&
      other.variableName == variableName;

  @override
  int get hashCode => Object.hash(kind, nodeId, channel, variableName);

  @override
  String toString() => 'ReferenceSuggestion($display)';
}

// The transitive set of node ids reachable from [nodeId] by following
// [edges] forward (source -> target), excluding [nodeId] itself. Referencing
// a descendant would close a cycle `validate_pipeline_startup` rejects
// (AC-004), so the builder below excludes this set from the suggestion
// list.
//
// Deliberately does not reuse `PipelineEditorController._introducesCycle`
// (`pipeline_editor_controller.dart`): that method is private and answers a
// different question ("would source->target close a cycle"); exporting a
// controller internal to this model helper would invert the dependency.
// Mirrors its iterative-DFS-with-visited-set shape so a malformed cyclic
// edge set terminates (`dag_cycle_guard_test.dart` hit the same hazard).
Set<String> descendantNodeIds(String nodeId, List<EditorEdge> edges) {
  final adjacency = <String, List<String>>{};
  for (final edge in edges) {
    adjacency.putIfAbsent(edge.source, () => []).add(edge.target);
  }
  final visited = <String>{};
  final stack = <String>[nodeId];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    final neighbours = adjacency[current];
    if (neighbours == null) continue;
    for (final next in neighbours) {
      if (visited.add(next)) stack.add(next);
    }
  }
  // A cyclic edge set could route back to [nodeId] itself; the contract is
  // "descendants", which excludes the node itself regardless.
  visited.remove(nodeId);
  return visited;
}

// Matches the leading `nodes.<ref>.` segment of a `${nodes.<ref>.<channel>}`
// token, capturing `<ref>` -- the node reference the engine's own
// `_extract_node_refs` (`pipeline/artalized_pipeline/engine.py`) would parse
// out of the same text.
final RegExp _nodeReferenceTokenPattern = RegExp(r'\$\{\s*nodes\.([^.}\s]+)\.');

// Synthesizes one [EditorEdge] per `${nodes.<ref>.<channel>}` token found in
// [node]'s `prompt` or `additionalContext` text, pointing from the
// referenced node to [node] itself -- mirroring how the engine's
// `_build_adjacency` treats those same fields as DAG edges (bug-002). These
// are never real canvas edges (no Input/merge reference backs them), so they
// exist only to widen the descendant-exclusion set below; nothing renders
// them on the canvas. `<ref>` is resolved against [mapKeyToId] first (the
// user-facing `mapKey` form authors actually type) and falls back to the raw
// token when it already names a node id directly.
Iterable<EditorEdge> _textReferenceEdges(
  EditorNode node,
  Map<String, String> mapKeyToId,
) {
  final edges = <EditorEdge>[];
  for (final text in [node.prompt, node.additionalContext]) {
    if (text == null || text.isEmpty) continue;
    for (final match in _nodeReferenceTokenPattern.allMatches(text)) {
      final ref = match.group(1)!;
      final sourceId = mapKeyToId[ref] ?? ref;
      edges.add(EditorEdge(source: sourceId, target: node.id));
    }
  }
  return edges;
}

// The output channel names [node] exposes, in deterministic order. Consults
// both output-block shapes a node may declare -- the REQ-PIPELINE-020
// routing block ([EditorNode.outputs]) and the REQ-PIPELINE-032 typed schema
// ([EditorNode.typedOutputs]) -- since they are mutually exclusive on a node
// and suggesting only the implicit `output` channel for a node that declares
// `success`/`failure` channels would make the feature useless on exactly the
// pipelines that need it most.
List<String> _channelNamesFor(EditorNode node) {
  final routing = node.outputs;
  if (routing != null) {
    return routing.allChannelNames.toList()..sort();
  }
  final typed = node.typedOutputs;
  if (typed != null && typed.isNotEmpty) {
    return typed.keys.map((key) => key.toString()).toList()..sort();
  }
  return const ['output'];
}

// Builds the full, unfiltered suggestion list for a field being edited on
// the node identified by [editedNodeId]: one `${nodes.<id>.<channel>}`
// suggestion per output channel of every node except [editedNodeId] and its
// current descendants (AC-002, AC-004), plus one `${pipeline.<name>}`
// suggestion per declared pipeline variable and pipeline input -- a
// `${pipeline.<name>}` reference resolves against both, since the engine's
// runtime variable scope is their merge (see `EditorPipelineState.inputs` /
// `.variables` doc comments).
//
// Order: node suggestions (by node id, then channel), then variables (by
// name) -- kept stable so the list does not visibly reorder while the user
// types.
List<ReferenceSuggestion> buildReferenceSuggestions({
  required String editedNodeId,
  required List<EditorNode> nodes,
  required List<EditorEdge> edges,
  Map<String, dynamic>? variables,
  Map<String, dynamic>? pipelineInputs,
}) {
  // bug-002: descendants must also account for edges the engine's own
  // `_build_adjacency` derives from `${nodes.*}` tokens inside a node's
  // `prompt` or `additionalContext` -- not only canvas Input/merge edges --
  // or a suggestion could offer a node that closes a cycle the engine
  // rejects at startup.
  final mapKeyToId = {for (final node in nodes) node.mapKey: node.id};
  final allEdges = [
    ...edges,
    for (final node in nodes) ..._textReferenceEdges(node, mapKeyToId),
  ];
  final excluded = {editedNodeId, ...descendantNodeIds(editedNodeId, allEdges)};
  final eligibleNodes = nodes.where((node) => !excluded.contains(node.id)).toList()
    ..sort((a, b) => a.mapKey.compareTo(b.mapKey));

  final nodeSuggestions = <ReferenceSuggestion>[
    for (final node in eligibleNodes)
      for (final channel in _channelNamesFor(node))
        ReferenceSuggestion(
          kind: ReferenceKind.nodeOutput,
          nodeId: node.mapKey,
          channel: channel,
          nodeDisplayName: node.displayName,
        ),
  ];

  final variableNames = <String>{
    ...?variables?.keys.map((key) => key.toString()),
    ...?pipelineInputs?.keys.map((key) => key.toString()),
  }.toList()
    ..sort();
  final variableSuggestions = <ReferenceSuggestion>[
    for (final name in variableNames)
      ReferenceSuggestion(
        kind: ReferenceKind.pipelineVariable,
        variableName: name,
      ),
  ];

  return [...nodeSuggestions, ...variableSuggestions];
}

// Case-insensitive filter over [suggestions]' [ReferenceSuggestion.display]
// form. An empty or whitespace-only [query] returns [suggestions] unfiltered
// so focusing the field alone opens a populated list (AC-002).
List<ReferenceSuggestion> filterReferenceSuggestions(
  List<ReferenceSuggestion> suggestions,
  String query,
) {
  final trimmedQuery = query.trim();
  if (trimmedQuery.isEmpty) return suggestions;
  final lowerQuery = trimmedQuery.toLowerCase();
  return suggestions
      .where((s) => s.display.toLowerCase().contains(lowerQuery))
      .toList();
}

// A partial `${...}` reference token found at or immediately before
// [caretOffset]. [start] is the index of the token's leading `$`; [end] is
// [caretOffset] itself (the token as typed so far); [query] is the text
// between the opening `${` and the caret, used to filter suggestions.
typedef ReferenceTokenSpan = ({int start, int end, String query});

// Finds the nearest `${` at or before [caretOffset] in [text] with no
// intervening `}` between it and the caret. Returns null when the caret is
// not inside a partial reference token -- plain prose, or a caret sitting
// right between an unpaired `$` and `{` before the token has actually
// opened.
ReferenceTokenSpan? referenceTokenAtCaret(String text, int caretOffset) {
  final caret = caretOffset.clamp(0, text.length);
  var tokenStart = -1;
  for (var i = caret - 1; i >= 0; i--) {
    if (text[i] == '}') return null;
    if (text[i] == r'$' && i + 1 < text.length && text[i + 1] == '{') {
      tokenStart = i;
      break;
    }
  }
  if (tokenStart < 0) return null;
  final queryStart = tokenStart + 2;
  if (queryStart > caret) return null;
  return (start: tokenStart, end: caret, query: text.substring(queryStart, caret));
}

// Replaces the partial reference token at [caretOffset] in [text] (or
// inserts at the caret when there is no such token) with [suggestion]'s
// [ReferenceSuggestion.display] form. Returns the new text and the caret
// offset immediately after the inserted token; text outside the replaced
// span is untouched.
({String text, int caret}) insertInlineReference(
  String text,
  int caretOffset,
  ReferenceSuggestion suggestion,
) {
  final insertion = suggestion.display;
  final token = referenceTokenAtCaret(text, caretOffset);
  if (token == null) {
    final caret = caretOffset.clamp(0, text.length);
    final newText = text.replaceRange(caret, caret, insertion);
    return (text: newText, caret: caret + insertion.length);
  }
  final newText = text.replaceRange(token.start, token.end, insertion);
  return (text: newText, caret: token.start + insertion.length);
}
