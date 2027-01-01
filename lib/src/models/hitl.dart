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

import 'dart:convert';

import 'package:flutter/foundation.dart';

// Minimal pending-item envelope pushed by the server when the pipeline engine
// surfaces a HITL item (REQ-SERVER-008 AC-001).
//
// [nodeId] is the stable DAG node identifier used to key pending items on the
// client. [nodeRunId] is the per-run execution id used in the hitl.get /
// hitl.respond WebSocket requests. The server sends both; older server builds
// that omit node_id fall back to nodeRunId so that test fixtures stay valid.
@immutable
class HitlPendingItem {
  const HitlPendingItem({
    required this.runId,
    required this.nodeId,
    required this.nodeRunId,
    required this.nodeLabel,
    required this.timestamp,
    this.turnIndex = 0,
    this.variableScope,
  });

  final String runId;
  // Stable DAG node id — used for client-side keying and DAG lookup.
  final String nodeId;
  // Per-run execution id — sent in hitl.get / hitl.respond requests.
  final String nodeRunId;
  final String nodeLabel;
  final String timestamp;
  // Conversation turn counter echoed back in hitl.respond.message so the
  // server can reject stale / replayed requests.
  final int turnIndex;

  // REQ-PIPELINE-030 AC-010 / bug-022: the raising node run's variable scope —
  // the boundary-membership discriminator, carried here for the same reason
  // [NodeOutputChunk.variableScope] and [DagNodeStateChange.variableScope]
  // carry it. `hitl.pending` is the third node-id-addressed push channel: it is
  // broadcast for every pending item of the run, a subpipeline's included, and
  // a node id may appear on both sides of the boundary. A consumer keying by
  // node id must apply `belongsToRunScope` before adopting the item. Null
  // against a server build predating the tag.
  final String? variableScope;

  factory HitlPendingItem.fromJson(Map<String, dynamic> json) {
    // REQ-PIPELINE-029: prefer `short_id` (the YAML key / DAG snapshot key)
    // over `node_id` (engine storage key, may be a UUID sibling). The monitor
    // pane reads `hitlPendingItems[<dag node id>]` via the snapshot's short
    // id, so the pending item must be keyed by short id too — see
    // REQ-UI-044 FB-001. Falls back to `node_id`, then `node_run_id` for
    // legacy server builds that omit both fields.
    final nodeRunId = json['node_run_id'] as String;
    return HitlPendingItem(
      runId: json['run_id'] as String,
      nodeId: (json['short_id'] ?? json['node_id']) as String? ?? nodeRunId,
      nodeRunId: nodeRunId,
      nodeLabel: json['node_label'] as String,
      timestamp: (json['timestamp'] ?? json['created_at'] ?? '') as String,
      turnIndex: (json['turn_index'] as int?) ?? 0,
      variableScope: json['variable_scope'] as String?,
    );
  }
}

// One resolved (or open) turn of a node's HITL conversation, returned by the
// `hitl.history` replay surface (REQ-UI-050 AC-016). Unlike a live
// [HitlPromptChunk] stream — which serves only the currently-open turn — a turn
// carries both the agent's [prompt] and the human's [response] (null while the
// turn is still open), so the unified thread screen can reconstruct the full
// chronological conversation when opened on an already-running or terminal node.
@immutable
class NodeThreadTurn {
  const NodeThreadTurn({
    required this.turnIndex,
    required this.prompt,
    this.response,
    this.reviewContent,
    this.choices = const [],
    this.answeredBy,
  });

  final int turnIndex;
  final String prompt;
  // The human's finalising reply for this turn, or null when the turn is still
  // open (the agent is waiting). Resolved turns always carry a response.
  final String? response;
  // The turn's `review` block, when it is a `type: review` node's decision.
  // History is the only source of it for a gate that was already waiting when
  // the thread opened: that prompt is never re-fetched through `hitl.get`.
  final ReviewPromptContent? reviewContent;

  // The options of the turn's `choice` block; empty for a free-text question.
  final List<HitlChoiceOption> choices;

  // Who gave [response]; null on an open turn, and for an answer whose author
  // the server did not record.
  final AnswerAuthor? answeredBy;

  factory NodeThreadTurn.fromJson(Map<String, dynamic> json) {
    return NodeThreadTurn(
      turnIndex: (json['turn_index'] as int?) ?? 0,
      prompt: json['prompt'] as String? ?? '',
      response: json['response'] as String?,
      reviewContent: ReviewPromptContent.fromContentBlocks(
        json['content_blocks'] as List<dynamic>?,
      ),
      choices: HitlChoiceOption.fromContentBlocks(
        json['content_blocks'] as List<dynamic>?,
      ),
      answeredBy: switch (json['answered_by']) {
        final Map<String, dynamic> author => AnswerAuthor.fromJson(author),
        _ => null,
      },
    );
  }
}

// The person who answered a turn (`answered_by` in `hitl.history`,
// REQ-SERVER-013).
@immutable
class AnswerAuthor {
  const AnswerAuthor({
    this.displayName,
    this.isOwner = false,
    this.isYou = false,
  });

  // The email address; null for someone who signed in without an account.
  final String? displayName;
  final bool isOwner;
  final bool isYou;

  factory AnswerAuthor.fromJson(Map<String, dynamic> json) => AnswerAuthor(
        displayName: json['display_name'] as String?,
        isOwner: json['is_owner'] == true,
        isYou: json['is_you'] == true,
      );
}

// One persisted agent output chunk replayed inside a `hitl.history` response
// (REQ-PIPELINE-058). [seq] is the per-node-run stream position the engine
// assigned on persist, so the thread controller can seed the transcript in
// stream order and drop a later live broadcast of the same chunk. [content]
// may carry the `[thinking] ` reasoning marker, exactly as the live
// `node.output_chunk` events do.
@immutable
class NodeThreadOutputChunk {
  const NodeThreadOutputChunk({
    required this.seq,
    required this.content,
    this.stream = 'stdout',
  });

  final int seq;
  final String content;
  final String stream;

  factory NodeThreadOutputChunk.fromJson(Map<String, dynamic> json) {
    return NodeThreadOutputChunk(
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      content: json['content'] as String? ?? '',
      stream: json['stream'] as String? ?? 'stdout',
    );
  }
}

// The full `hitl.history` replay response for a `(run_id, node_id)` pair
// (REQ-UI-050 AC-016). Carries the [turns] plus the [nodeRunId] the server
// resolved for the DAG node id — the per-run execution id needed by
// `hitl.get` / `hitl.respond`. The screen keys history on the DAG node id (a
// thread opened from the drawer on a paused/terminal node has no node_run_id),
// so the server resolves and echoes the node_run_id back. Carrying it here —
// rather than re-deriving it from a pending push — lets the controller become
// self-sufficient: a node opened paused from the drawer can show its input
// controls without depending on an out-of-band pending replay (bug-001).
// [nodeRunId] is null only when the node never produced a node run.
//
// [outputChunks] replays the node run's persisted agent output stream
// (REQ-PIPELINE-058) in seq order, so a thread opened on an already-running
// or terminal node seeds the streamed transcript — not only the HITL turns.
// Empty when the node produced no output stream, or against a server that
// predates the field.
@immutable
class NodeThreadHistory {
  const NodeThreadHistory({
    required this.nodeRunId,
    required this.turns,
    this.outputChunks = const [],
  });

  final String? nodeRunId;
  final List<NodeThreadTurn> turns;
  final List<NodeThreadOutputChunk> outputChunks;

  factory NodeThreadHistory.fromJson(Map<String, dynamic> json) {
    final turns = ((json['turns'] as List<dynamic>?) ?? const [])
        .map((t) => NodeThreadTurn.fromJson(t as Map<String, dynamic>))
        .toList(growable: false);
    final outputChunks = ((json['output_chunks'] as List<dynamic>?) ?? const [])
        .map((c) => NodeThreadOutputChunk.fromJson(c as Map<String, dynamic>))
        .toList(growable: false);
    return NodeThreadHistory(
      nodeRunId: json['node_run_id'] as String?,
      turns: turns,
      outputChunks: outputChunks,
    );
  }
}

// A single ordered chunk of prompt content streamed by the server in response
// to a `hitl.get` request (REQ-SERVER-008 AC-002).
@immutable
class HitlPromptChunk {
  const HitlPromptChunk({
    required this.runId,
    required this.nodeRunId,
    required this.content,
    required this.isFinal,
    this.reviewContent,
    this.choices = const [],
  });

  final String runId;
  final String nodeRunId;
  final String content;
  final bool isFinal;

  // REQ-PIPELINE-051 AC-006: non-null only on the final chunk of a `review`
  // node's turn — the `content_blocks` entry of `type: "review"` (REQ-SERVER-009's
  // structured-content extension), parsed into a dedicated review-decision
  // surface distinct from the plain agent-dialogue reply control.
  final ReviewPromptContent? reviewContent;

  // The options of a `choice` block (REQ-SERVER-009), carried by the final
  // chunk; empty for a free-text question.
  final List<HitlChoiceOption> choices;

  factory HitlPromptChunk.fromJson(Map<String, dynamic> json) {
    return HitlPromptChunk(
      runId: json['run_id'] as String,
      nodeRunId: json['node_run_id'] as String,
      content: json['content'] as String,
      isFinal: (json['is_final'] ?? json['final']) as bool? ?? false,
      reviewContent: ReviewPromptContent.fromContentBlocks(
        json['content_blocks'] as List<dynamic>?,
      ),
      choices: HitlChoiceOption.fromContentBlocks(
        json['content_blocks'] as List<dynamic>?,
      ),
    );
  }
}

// One option of a `choice` content block (REQ-SERVER-009 AC-002). [value] is
// what goes back as `selected_choice`; [label] is what the human reads.
@immutable
class HitlChoiceOption {
  const HitlChoiceOption({required this.label, required this.value});

  final String label;
  final String value;

  // Options of the first `choice` block only, the one the server validates
  // `selected_choice` against. An option is `{label, value}` or a bare string
  // standing for both; anything else is skipped.
  static List<HitlChoiceOption> fromContentBlocks(List<dynamic>? blocks) {
    for (final raw in blocks ?? const <dynamic>[]) {
      if (raw is! Map<String, dynamic> || raw['type'] != 'choice') {
        continue;
      }
      final options = raw['options'];
      if (options is! List<dynamic>) {
        return const [];
      }
      return [
        for (final option in options)
          if (option is String)
            HitlChoiceOption(label: option, value: option)
          else if (option is Map<String, dynamic> && option['value'] != null)
            HitlChoiceOption(
              label: '${option['label'] ?? option['value']}',
              value: '${option['value']}',
            ),
      ];
    }
    return const [];
  }

  @override
  bool operator ==(Object other) =>
      other is HitlChoiceOption && other.label == label && other.value == value;

  @override
  int get hashCode => Object.hash(label, value);
}

// REQ-PIPELINE-129: the decision form a producer declares in
// `produces.decision_form`, as the engine threads it onto the review content
// block. Names which keys of each row hold the label, the context, the one
// closed-choice value and the free-text fields; the review panel renders one
// card per row from it.
@immutable
class DecisionForm {
  const DecisionForm({
    required this.rowsKey,
    required this.labelKey,
    required this.contextKey,
    required this.choiceKey,
    required this.choices,
    this.textFields = const [],
    this.picturesKey,
  });

  final String rowsKey;
  final String labelKey;
  final String contextKey;
  final String choiceKey;
  final List<String> choices;
  final List<String> textFields;

  // The row key holding the pictures shown under each row, never edited; null
  // when the form declares none or the server predates the key.
  final String? picturesKey;

  // The pictures of [row], one entry per declared picture. An entry that cannot
  // be read becomes a picture with no address, so the view says it cannot be
  // shown instead of leaving it out.
  List<DecisionPicture> picturesOf(Map<String, dynamic> row) {
    final raw = row[picturesKey];
    if (raw == null) {
      return const [];
    }
    final entries = raw is List<dynamic> ? raw : [raw];
    return [for (final entry in entries) DecisionPicture.fromJson(entry)];
  }

  // Returns null on any malformed shape, so a bad form degrades to the plain
  // in-band output view instead of breaking the review surface.
  static DecisionForm? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final rowsKey = raw['rows'];
    final labelKey = raw['label'];
    final contextKey = raw['context'];
    final choice = raw['choice'];
    final picturesKey = raw['pictures'];
    if (rowsKey is! String ||
        labelKey is! String ||
        contextKey is! String ||
        choice is! Map<String, dynamic>) {
      return null;
    }
    final choiceKey = choice['key'];
    final choices = _stringList(choice['choices']);
    final textFields = raw.containsKey('text_fields')
        ? _stringList(raw['text_fields'])
        : const <String>[];
    if (choiceKey is! String ||
        choices == null ||
        choices.isEmpty ||
        textFields == null) {
      return null;
    }
    return DecisionForm(
      rowsKey: rowsKey,
      labelKey: labelKey,
      contextKey: contextKey,
      choiceKey: choiceKey,
      choices: choices,
      textFields: textFields,
      picturesKey: picturesKey is String ? picturesKey : null,
    );
  }

  static List<String>? _stringList(Object? raw) {
    if (raw is! List<dynamic> || raw.any((entry) => entry is! String)) {
      return null;
    }
    return raw.cast<String>().toList(growable: false);
  }

  @override
  bool operator ==(Object other) =>
      other is DecisionForm &&
      other.rowsKey == rowsKey &&
      other.labelKey == labelKey &&
      other.contextKey == contextKey &&
      other.choiceKey == choiceKey &&
      listEquals(other.choices, choices) &&
      listEquals(other.textFields, textFields) &&
      other.picturesKey == picturesKey;

  @override
  int get hashCode => Object.hash(
    rowsKey,
    labelKey,
    contextKey,
    choiceKey,
    Object.hashAll(choices),
    Object.hashAll(textFields),
    picturesKey,
  );
}

// One picture of a decision-form row: where it stands ([caption]), its
// description, and its address, null when there is none the app may open.
@immutable
class DecisionPicture {
  const DecisionPicture({
    required this.url,
    required this.caption,
    required this.description,
  });

  // Never throws and never drops an entry; only an http(s) address is kept.
  factory DecisionPicture.fromJson(Object? raw) {
    final entry = raw is Map<String, dynamic> ? raw : const <String, dynamic>{};
    String text(String key) => entry[key] is String ? entry[key] as String : '';
    final address = Uri.tryParse(text('url'));
    final canOpen =
        address != null &&
        (address.isScheme('http') || address.isScheme('https')) &&
        address.host.isNotEmpty;
    return DecisionPicture(
      url: canOpen ? address.toString() : null,
      caption: text('caption'),
      description: text('description'),
    );
  }

  final String? url;
  final String caption;
  final String description;
}

// The data a `type: review` node's pending decision surface renders
// (REQ-PIPELINE-051 AC-003/AC-006): the referenced producer node's current
// in-band output and/or its declared out-of-band side-effect paths.
@immutable
class ReviewPromptContent {
  const ReviewPromptContent({
    required this.producerNodeId,
    this.inBandOutput,
    this.outOfBandPaths = const [],
    this.decisionForm,
    this.outputSchema,
  });

  final String producerNodeId;
  final String? inBandOutput;
  final List<String> outOfBandPaths;

  // REQ-PIPELINE-129: non-null only when the producer declared a well-formed
  // `produces.decision_form`.
  final DecisionForm? decisionForm;

  // The producer's raw typed output schema, when the block carries one.
  final Map<String, dynamic>? outputSchema;

  // The in-band output decoded as the producer's typed output object; null
  // when it is absent or not a JSON object (a plain-text producer).
  Map<String, dynamic>? get typedOutput {
    final raw = inBandOutput;
    if (raw == null) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  // The form's rows as editable maps. The rows value is decoded a second time
  // when a producer emitted it as a JSON string. Empty when there is no form
  // or the rows cannot be read, which is the plain-view fallback.
  List<Map<String, dynamic>> get formRows {
    final form = decisionForm;
    final output = typedOutput;
    if (form == null || output == null) {
      return const [];
    }
    Object? rows = output[form.rowsKey];
    if (rows is String) {
      try {
        rows = jsonDecode(rows);
      } on FormatException {
        return const [];
      }
    }
    if (rows is! List<dynamic> ||
        rows.any((row) => row is! Map<String, dynamic>)) {
      return const [];
    }
    return rows.cast<Map<String, dynamic>>().toList(growable: false);
  }

  // Whether the panel renders the decision form rather than the plain output.
  bool get hasReadableDecisionForm => formRows.isNotEmpty;

  // Finds the single `type: "review"` block in a turn's `content_blocks`
  // list, if any — the same discriminator the server's `_is_review_item`
  // uses to route `hitl.review.decide` versus `hitl.respond.accept`. Returns
  // null for every plain agent-dialogue turn (no review block, or no
  // `content_blocks` at all).
  static ReviewPromptContent? fromContentBlocks(List<dynamic>? blocks) {
    if (blocks == null) {
      return null;
    }
    for (final raw in blocks) {
      if (raw is! Map<String, dynamic> || raw['type'] != 'review') {
        continue;
      }
      final producerNodeId = raw['producer_node_id'] as String?;
      if (producerNodeId == null) {
        continue;
      }
      final rawPaths = raw['out_of_band_paths'] as List<dynamic>?;
      final rawSchema = raw['output_schema'];
      return ReviewPromptContent(
        producerNodeId: producerNodeId,
        inBandOutput: raw['in_band_output'] as String?,
        outOfBandPaths:
            rawPaths?.whereType<String>().toList(growable: false) ?? const [],
        decisionForm: DecisionForm.fromJson(raw['decision_form']),
        outputSchema: rawSchema is Map<String, dynamic> ? rawSchema : null,
      );
    }
    return null;
  }
}
