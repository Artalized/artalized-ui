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

import 'deep_audit.dart';
import 'run_audit.dart';

// REQ-SERVER-039: parsed shapes of the server's `node_history`,
// `node_history_execution` and `node_history_storage` messages. The server owns
// every figure; the client only parses and renders them.

int? _intOrNull(Object? raw) => raw is num ? raw.toInt() : null;

double? _doubleOrNull(Object? raw) => raw is num ? raw.toDouble() : null;

@immutable
class NodeExecutionSummary {
  const NodeExecutionSummary({
    required this.nodeRunId,
    required this.runId,
    required this.status,
    this.startedAt,
    this.endedAt,
    this.durationSeconds,
    this.attempt,
    this.definitionHash,
    this.packRevision,
    this.servedModel,
    this.bindingProfile,
    this.subRunDepth,
    this.totalTokens,
    this.detailPruned = false,
    this.nodeIdentity,
  });

  final String nodeRunId;
  final String runId;
  final String status;
  final String? startedAt;
  final String? endedAt;
  final double? durationSeconds;
  final int? attempt;
  final String? definitionHash;
  final String? packRevision;
  final String? servedModel;
  final String? bindingProfile;
  final int? subRunDepth;
  final int? totalTokens;
  final bool detailPruned;
  // `<pack>:<pipeline>/<node_id>`, the key node_history.list queries by.
  final String? nodeIdentity;

  factory NodeExecutionSummary.fromJson(Map<String, dynamic> json) {
    return NodeExecutionSummary(
      nodeRunId: json['node_run_id'] as String? ?? '',
      runId: json['run_id'] as String? ?? '',
      status: json['status'] as String? ?? 'unknown',
      startedAt: json['start_timestamp'] as String?,
      endedAt: json['end_timestamp'] as String?,
      durationSeconds: _doubleOrNull(json['duration_seconds']),
      attempt: _intOrNull(json['attempt']),
      definitionHash: json['definition_hash'] as String?,
      packRevision: json['pack_revision'] as String?,
      servedModel: json['served_model'] as String?,
      bindingProfile: json['binding_profile'] as String?,
      subRunDepth: _intOrNull(json['sub_run_depth']),
      totalTokens: _intOrNull(json['total_tokens']),
      detailPruned: json['detail_pruned'] == true,
      nodeIdentity: json['node_identity'] as String?,
    );
  }
}

@immutable
class NodeHistoryPage {
  const NodeHistoryPage({required this.executions, this.nextCursor});

  final List<NodeExecutionSummary> executions;
  final String? nextCursor;

  factory NodeHistoryPage.fromJson(Map<String, dynamic> json) {
    final raw = json['executions'];
    return NodeHistoryPage(
      executions: [
        if (raw is List)
          for (final entry in raw)
            if (entry is Map<String, dynamic>)
              NodeExecutionSummary.fromJson(entry),
      ],
      nextCursor: json['next_cursor'] as String?,
    );
  }
}

@immutable
class NodeHistoryTurn {
  const NodeHistoryTurn({
    required this.turnIndex,
    this.turnKind,
    this.source,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.subAgentToolUseId,
    this.subAgentType,
    this.subAgentParentTurnIndex,
  });

  final int turnIndex;
  final String? turnKind;
  // The tool name for a tool turn, the prompt source otherwise.
  final String? source;
  final int? inputTokens;
  final int? outputTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;

  // REQ-PIPELINE-119: set only on a turn of a dispatched sub-agent. It names
  // the dispatching tool use, the sub-agent's type and the main-agent turn
  // that dispatched it; a main-agent turn carries none of them.
  final String? subAgentToolUseId;
  final String? subAgentType;
  final int? subAgentParentTurnIndex;

  bool get isSubAgent => subAgentToolUseId != null;

  factory NodeHistoryTurn.fromJson(Map<String, dynamic> json) {
    final tool = json['tool_name'] as String?;
    final marker = json['sub_agent'];
    final subAgent = marker is Map<String, dynamic> ? marker : null;
    return NodeHistoryTurn(
      turnIndex: _intOrNull(json['turn_index']) ?? 0,
      turnKind: json['turn_kind'] as String?,
      source: (tool != null && tool.isNotEmpty)
          ? tool
          : json['prompt_source'] as String?,
      inputTokens: _intOrNull(json['input_tokens']),
      outputTokens: _intOrNull(json['output_tokens']),
      cacheReadTokens: _intOrNull(json['cache_read_tokens']),
      cacheWriteTokens: _intOrNull(json['cache_write_tokens']),
      subAgentToolUseId: subAgent?['tool_use_id'] as String?,
      subAgentType: subAgent?['type'] as String?,
      subAgentParentTurnIndex: _intOrNull(subAgent?['parent_turn_index']),
    );
  }
}

/// REQ-PIPELINE-124: one file a context source loaded, with its attributed tokens.
@immutable
class InstructionSourceFile {
  const InstructionSourceFile({
    required this.path,
    this.tokens,
    this.note,
    this.attributedTo,
  });

  final String path;
  final int? tokens;
  // `managed_block_excluded` or `unpaired_managed_marker`; null when none.
  final String? note;
  // The earlier source that already counted this file's tokens; null when
  // this source owns them.
  final String? attributedTo;

  factory InstructionSourceFile.fromJson(Map<String, dynamic> json) {
    return InstructionSourceFile(
      path: json['path']?.toString() ?? '',
      tokens: _intOrNull(json['tokens']),
      note: json['note'] as String?,
      attributedTo: json['attributed_to'] as String?,
    );
  }
}

/// REQ-PIPELINE-124: a preset or explicit file entry a node loaded into its
/// isolated session, with the prefix tokens attributed to it and the matches
/// it skipped (`path` plus `reason`).
@immutable
class InstructionSource {
  const InstructionSource({
    required this.source,
    this.level,
    this.tokens,
    this.files = const [],
    this.skipped = const [],
  });

  // `preset:<name>` or `file:<entry>`.
  final String source;
  // Where the declaration came from: node, overlay:node, pipeline,
  // overlay:pipeline or workspace.
  final String? level;
  final int? tokens;
  final List<InstructionSourceFile> files;
  final List<Map<String, String>> skipped;

  factory InstructionSource.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'];
    final rawSkipped = json['skipped'];
    return InstructionSource(
      source: json['source']?.toString() ?? '',
      level: json['level'] as String?,
      tokens: _intOrNull(json['tokens']),
      files: [
        if (rawFiles is List)
          for (final file in rawFiles)
            if (file is Map<String, dynamic>)
              InstructionSourceFile.fromJson(file),
      ],
      skipped: [
        if (rawSkipped is List)
          for (final entry in rawSkipped)
            if (entry is Map)
              {
                for (final field in entry.entries)
                  field.key.toString(): field.value.toString(),
              },
      ],
    );
  }
}

/// REQ-PIPELINE-111: the prefix an execution's latest attempt started with,
/// split into components. A `null` figure is unknown (never zero); the
/// [derivation] map names how each figure was obtained, keyed `total`,
/// `assistant_base`, `mcp_tool_schemas`, `instruction_files`, `listings` and
/// `node_prompt`.
@immutable
class NodePrefixComposition {
  const NodePrefixComposition({
    this.attemptNumber,
    this.source,
    this.totalTokens,
    this.assistantBaseTokens,
    this.mcpToolSchemaTokens,
    this.instructionFileTokens,
    this.instructionSources,
    this.listingTokens,
    this.nodePromptTokens,
    this.unattributedTokens,
    this.derivation = const {},
  });

  final int? attemptNumber;
  final String? source;
  final int? totalTokens;
  final int? assistantBaseTokens;
  final int? mcpToolSchemaTokens;
  final int? instructionFileTokens;
  // REQ-PIPELINE-124: per-source split of [instructionFileTokens]; null when the
  // node declared no context sources.
  final List<InstructionSource>? instructionSources;
  final int? listingTokens;
  final int? nodePromptTokens;
  final int? unattributedTokens;
  final Map<String, String> derivation;

  factory NodePrefixComposition.fromJson(Map<String, dynamic> json) {
    final rawDerivation = json['derivation'];
    final rawSources = json['instruction_sources'];
    return NodePrefixComposition(
      attemptNumber: _intOrNull(json['attempt_number']),
      source: json['source'] as String?,
      totalTokens: _intOrNull(json['total_tokens']),
      assistantBaseTokens: _intOrNull(json['assistant_base_tokens']),
      mcpToolSchemaTokens: _intOrNull(json['mcp_tool_schema_tokens']),
      instructionFileTokens: _intOrNull(json['instruction_file_tokens']),
      instructionSources: rawSources is List
          ? [
              for (final source in rawSources)
                if (source is Map<String, dynamic>)
                  InstructionSource.fromJson(source),
            ]
          : null,
      listingTokens: _intOrNull(json['listing_tokens']),
      nodePromptTokens: _intOrNull(json['node_prompt_tokens']),
      unattributedTokens: _intOrNull(json['unattributed_tokens']),
      derivation: {
        if (rawDerivation is Map)
          for (final entry in rawDerivation.entries)
            if (entry.value != null)
              entry.key.toString(): entry.value.toString(),
      },
    );
  }
}

@immutable
class NodeExecutionDetail {
  const NodeExecutionDetail({
    required this.summary,
    this.inputs,
    this.output,
    this.retries,
    this.watchdogRecoveries,
    this.failureReason,
    this.failureDiagnostic,
    this.turns = const [],
    this.prefixComposition,
    this.auditVerdicts = const [],
    this.auditTokens,
    this.deepVerdicts = const [],
  });

  final NodeExecutionSummary summary;
  // Null once the server pruned the execution's detail.
  final Map<String, dynamic>? inputs;
  final String? output;
  final int? retries;
  final int? watchdogRecoveries;
  final String? failureReason;
  final String? failureDiagnostic;
  final List<NodeHistoryTurn> turns;
  // Null when the server recorded no prefix composition or retention pruned it.
  final NodePrefixComposition? prefixComposition;
  // REQ-PIPELINE-107: the run audit's verdicts for this execution; empty when
  // it was never audited.
  final List<AuditVerdict> auditVerdicts;
  // The audit's measured token cost of this execution: one auditor session
  // judged all its scopes. Null when no session judged it (every verdict cached
  // or unauditable) or the binding reported no usage (the mock never does).
  final AuditTokens? auditTokens;
  // REQ-UI-138: the deep audit verdicts that rest on this execution, among
  // others. They judge the node's definition, not this execution alone.
  final List<DeepVerdict> deepVerdicts;

  factory NodeExecutionDetail.fromJson(Map<String, dynamic> json) {
    final rawInputs = json['inputs'];
    final rawTurns = json['turns'];
    final rawComposition = json['prefix_composition'];
    final diagnostic = json['failure_diagnostic'];
    return NodeExecutionDetail(
      summary: NodeExecutionSummary.fromJson(json),
      inputs: rawInputs is Map<String, dynamic> ? rawInputs : null,
      output: json['output']?.toString(),
      retries: _intOrNull(json['retries']),
      watchdogRecoveries: _intOrNull(json['watchdog_recoveries']),
      failureReason: json['failure_reason'] as String?,
      failureDiagnostic: diagnostic?.toString(),
      turns: [
        if (rawTurns is List)
          for (final turn in rawTurns)
            if (turn is Map<String, dynamic>) NodeHistoryTurn.fromJson(turn),
      ],
      prefixComposition: rawComposition is Map<String, dynamic>
          ? NodePrefixComposition.fromJson(rawComposition)
          : null,
      auditVerdicts: AuditVerdict.parseList(json['audit_verdicts']),
      auditTokens: AuditTokens.tryParse(json['audit_tokens']),
      deepVerdicts: DeepVerdict.parseList(json['deep_audit_verdicts']),
    );
  }
}

@immutable
class NodeHistoryStorage {
  const NodeHistoryStorage({
    this.capBytes,
    this.currentBytes,
    this.blobBytes,
  });

  final int? capBytes;
  final int? currentBytes;
  final int? blobBytes;

  factory NodeHistoryStorage.fromJson(Map<String, dynamic> json) {
    return NodeHistoryStorage(
      capBytes: _intOrNull(json['cap_bytes']),
      currentBytes: _intOrNull(json['current_bytes']),
      blobBytes: _intOrNull(json['blob_bytes']),
    );
  }
}
