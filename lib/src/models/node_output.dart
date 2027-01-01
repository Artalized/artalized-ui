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

import 'node_integration.dart';

// REQ-UI-078 AC-002: whether the engine's Agent Watchdog recovered this
// node's output (`output_detail.recovered_by_watchdog`), and the confidence
// score it signaled (`output_detail.watchdog_confidence`) when so. Carried on
// the base class -- not a per-kind extra -- because the engine stamps the
// marker onto ANY node kind's output_detail blob regardless of its `kind` tag
// (`_build_node_output_detail` in engine.py), so every subtype must be able
// to report it without re-deriving from the raw detail map.
sealed class NodeOutput {
  NodeOutput({
    this.recoveredByWatchdog = false,
    this.watchdogConfidence,
    this.integration,
  });

  final bool recoveredByWatchdog;
  final double? watchdogConfidence;

  // REQ-PIPELINE-123: the patch integration the server started (or declined
  // to start) for this node's proven repair; the node run's top-level
  // `integration` object, not part of `output_detail`.
  final NodeIntegration? integration;
}

final class AgentNodeOutput extends NodeOutput {
  AgentNodeOutput({
    required this.transcript,
    super.recoveredByWatchdog,
    super.watchdogConfidence,
    super.integration,
  });

  final String transcript;
}

final class ScriptNodeOutput extends NodeOutput {
  ScriptNodeOutput({
    required this.stdout,
    required this.stderr,
    this.routedChannel,
    super.recoveredByWatchdog,
    super.watchdogConfidence,
    super.integration,
  });

  final String stdout;
  final String stderr;

  // REQ-PIPELINE-057 bug-001: for a routing script node (one with an
  // outputs_config) the engine matched a routing channel and the node's
  // `output` is the channel KEY, not the script text. `stdout`/`stderr` carry
  // the real script output and `routedChannel` the matched channel so the
  // monitor can show both, instead of mislabelling the channel key as STDOUT.
  // Null for plain (non-routing) script nodes.
  final String? routedChannel;
}

final class AgentRouterNodeOutput extends NodeOutput {
  AgentRouterNodeOutput({
    required this.branchDecision,
    this.rationale,
    super.recoveredByWatchdog,
    super.watchdogConfidence,
    super.integration,
  });

  final String branchDecision;

  // REQ-PIPELINE-057: the criteria the agent router node evaluated to reach its
  // branch decision (the node's resolved additional_context). Null when the
  // engine did not record a rationale.
  final String? rationale;
}

// REQ-UI-058 arch-002: a converge-form merge node passes through the output of
// whichever branch resolved first (engine.py). That pass-through is captured
// and surfaced so a supervisor can see which branch's output the merge carried
// forward, instead of only a static "All branches synchronised." A pure
// sync-barrier merge produces no output and never yields this type (its
// node_run has no recorded output), so it still reaches the completion card.
final class MergeNodeOutput extends NodeOutput {
  MergeNodeOutput({
    required this.passThrough,
    this.sourceLabel,
    super.recoveredByWatchdog,
    super.watchdogConfidence,
    super.integration,
  });

  // The resolving branch's output, passed through verbatim.
  final String passThrough;

  // The upstream node whose output was passed through, when the engine
  // recorded it. Null when unknown.
  final String? sourceLabel;
}

// REQ-PIPELINE-135 AC-004: the declared ending of a called pipeline that a
// `pipeline` node captured (`capture_ending`) instead of letting it end the
// caller's run. `endStatus` is `completed`, `halted` or `failed`.
final class CapturedEnding {
  const CapturedEnding({required this.endStatus, required this.endMessage});

  final String endStatus;
  final String endMessage;

  // Reads the `captured_ending` object of a `pipeline` node run's
  // `output_detail`; null when the callee completed (the engine writes a JSON
  // null) or the value is not an object.
  static CapturedEnding? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return CapturedEnding(
      endStatus: (json['end_status'] as String?) ?? '',
      endMessage: (json['end_message'] as String?) ?? '',
    );
  }
}

// REQ-PIPELINE-135 AC-004: a `pipeline` node that declares `capture_ending`
// records `{"kind": "pipeline", "captured_ending": {...} | null}` in its node
// run's output_detail, so the monitor tells a captured ending from a callee
// that completed.
final class PipelineNodeOutput extends NodeOutput {
  PipelineNodeOutput({
    required this.text,
    this.capturedEnding,
    super.recoveredByWatchdog,
    super.watchdogConfidence,
    super.integration,
  });

  // The call node's own `output` (the callee's terminal output).
  final String text;

  // Null when the callee completed without ending.
  final CapturedEnding? capturedEnding;
}

// REQ-PIPELINE-057: build a structured NodeOutput from a node_run record
// returned by `runs.get`. The engine writes `output` (human-readable text)
// and an optional `output_detail` JSON blob tagging the node kind and carrying
// type-specific extras (logic selected_channel + criteria). Returns null when
// the node has no recorded output (so the caller can fall through to its
// explicit no-output state rather than rendering an empty panel).
NodeOutput? parseNodeRunOutput(Map<String, dynamic> nodeRun) {
  final output = nodeRun['output'] as String?;
  final rawDetail = nodeRun['output_detail'] as String?;

  Map<String, dynamic> detail = const {};
  if (rawDetail != null && rawDetail.isNotEmpty) {
    final decoded = jsonDecode(rawDetail);
    if (decoded is Map<String, dynamic>) {
      detail = decoded;
    }
  }
  final kind = detail['kind'] as String?;

  // REQ-PIPELINE-058: `runs.get` folds a completed agent node's persisted
  // incremental reasoning/tool-call stream into `output_chunks`. When present,
  // it is the full transcript to replay in the detail pane (AC-005); the final
  // structured `output` is a subset of it. Concatenate the chunks in order.
  final rawChunks = nodeRun['output_chunks'];
  final chunkTranscript = (rawChunks is List)
      ? rawChunks.whereType<String>().join('\n')
      : '';

  if (output == null && kind == null && chunkTranscript.isEmpty) {
    return null;
  }

  // REQ-UI-078 AC-002: the engine merges these two keys into the
  // output_detail blob of ANY node kind that reached a terminal failure and
  // was then recovered by the Agent Watchdog (`_build_node_output_detail`),
  // so they are read once here and threaded into whichever subtype the
  // switch below constructs, rather than re-derived per case.
  final recoveredByWatchdog = detail['recovered_by_watchdog'] == true;
  final rawConfidence = detail['watchdog_confidence'];
  final watchdogConfidence = rawConfidence is num
      ? rawConfidence.toDouble()
      : null;
  final integration = NodeIntegration.fromJson(nodeRun['integration']);

  switch (kind) {
    case 'agent_router':
    // Output recorded before the rename (artalized REQ-PIPELINE-132).
    case 'logic':
      final channel = (detail['selected_channel'] as String?) ?? output ?? '';
      return AgentRouterNodeOutput(
        branchDecision: channel,
        rationale: detail['criteria'] as String?,
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
    case 'script':
      // Routing script node: the engine recorded the real stdout/stderr and the
      // matched channel in the detail blob, because `output` is the channel key
      // (bug-001). Prefer those; fall back to `output` as stdout for a plain
      // (non-routing) script node where the detail carries no stdout.
      final routedChannel = detail['routed_channel'] as String?;
      final detailStdout = detail['stdout'] as String?;
      final detailStderr = detail['stderr'] as String?;
      if (routedChannel != null) {
        return ScriptNodeOutput(
          stdout: detailStdout ?? '',
          stderr: detailStderr ?? '',
          routedChannel: routedChannel,
          recoveredByWatchdog: recoveredByWatchdog,
          watchdogConfidence: watchdogConfidence,
          integration: integration,
        );
      }
      // REQ-UI-058 bug-013 / REQ-UI-036 AC-005: a failed script's captured
      // output_detail carries stdout/stderr (no routed channel). Surface them
      // so the Failure Detail sub-section can render the stderr tail; fall back
      // to the plain `output` as stdout for a successful non-routing script.
      if (detailStdout != null || detailStderr != null) {
        return ScriptNodeOutput(
          stdout: detailStdout ?? '',
          stderr: detailStderr ?? '',
          recoveredByWatchdog: recoveredByWatchdog,
          watchdogConfidence: watchdogConfidence,
          integration: integration,
        );
      }
      return ScriptNodeOutput(
        stdout: output ?? '',
        stderr: '',
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
    case 'agent':
      // Prefer the replayed incremental stream so a completed run shows the
      // full reasoning/tool-call transcript, not only the final result.
      return AgentNodeOutput(
        transcript: chunkTranscript.isNotEmpty
            ? chunkTranscript
            : (output ?? ''),
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
    case 'merge':
      // REQ-UI-058 arch-002: a converge-form merge's pass-through output. The
      // engine only tags `kind: merge` when it carried a non-empty
      // pass-through (a sync barrier leaves the node_run output-less), so a
      // null/empty output here means nothing to surface.
      final passThrough = output ?? '';
      if (passThrough.isEmpty) {
        return null;
      }
      return MergeNodeOutput(
        passThrough: passThrough,
        sourceLabel: detail['source_label'] as String?,
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
    case 'pipeline':
      final capturedEnding = CapturedEnding.fromJson(detail['captured_ending']);
      if ((output ?? '').isEmpty && capturedEnding == null) {
        return null;
      }
      return PipelineNodeOutput(
        text: output ?? '',
        capturedEnding: capturedEnding,
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
    default:
      // No type tag (or an unknown one): surface the raw text as a transcript.
      // Covers the minimal `{"kind": "recovered"}` blob engine.py stamps for a
      // recovered node whose type carries no other type-specific detail (e.g.
      // watch, fan-out, pipeline) -- recoveredByWatchdog/watchdogConfidence
      // still thread through even though this reads as a bare transcript.
      return AgentNodeOutput(
        transcript: chunkTranscript.isNotEmpty
            ? chunkTranscript
            : (output ?? ''),
        recoveredByWatchdog: recoveredByWatchdog,
        watchdogConfidence: watchdogConfidence,
        integration: integration,
      );
  }
}
