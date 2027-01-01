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

import '../copy/copy_format.dart';
import '../editor/pipeline_yaml_parser.dart';
import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';

// REQ-UI-086: the docked launch panel's explain header and topology preview
// are both derived client-side from a pipeline's YAML text plus the runs the
// client already holds -- no new server field is introduced. This module is
// the pure-Dart derivation; the panel widget only renders it.

/// Immutable summary of a pipeline's YAML, derived once and consumed by the
/// docked launch panel's explain header and topology preview.
@immutable
class PipelineLaunchSummary {
  const PipelineLaunchSummary({
    required this.summary,
    required this.nodeCount,
    required this.isInteractive,
    required this.runLane,
    required this.generatedSummary,
    required this.topology,
  });

  /// The YAML's leading comment block (author-written), trimmed. Empty when
  /// the file opens with no comment block.
  final String summary;

  /// `state.nodes.length` from the parsed pipeline. Zero when the YAML
  /// failed to parse.
  final int nodeCount;

  /// True when any node is `interactive: true`, or is a `hitl`/`review` node.
  final bool isInteractive;

  /// The start node's declared `run_lane`, defaulting to `'main'`. Mirrors
  /// the engine's own fallback in `run_monitor.py` -- this is NOT a git
  /// branch.
  final String runLane;

  /// One-line fallback used when [summary] is empty, e.g.
  /// `2 nodes (start, agent) · binding profile: mock`.
  final String generatedSummary;

  /// Read-only topology preview for `ListDagRenderer`. Null when the YAML
  /// failed to parse -- the panel degrades to text-only, it never throws.
  final DagSnapshot? topology;

  /// Derives a [PipelineLaunchSummary] from a pipeline's raw YAML text. Never
  /// throws: a parse failure yields [nodeCount] `0`, [topology] `null` and
  /// the raw leading comment block still populated.
  factory PipelineLaunchSummary.fromYaml(String yaml) {
    final comment = _leadingComment(yaml);
    final parsed = parsePipelineYaml(yaml);
    final state = parsed.state;

    if (state == null) {
      return PipelineLaunchSummary(
        summary: comment,
        nodeCount: 0,
        isInteractive: false,
        runLane: 'main',
        generatedSummary: '',
        topology: null,
      );
    }

    return PipelineLaunchSummary(
      summary: comment,
      nodeCount: state.nodes.length,
      isInteractive: _isInteractive(state.nodes),
      runLane: _runLaneFor(state.nodes),
      generatedSummary: _generatedSummaryFor(state),
      topology: _topologyFor(state),
    );
  }
}

// Consecutive lines from the top of the file that start with `#` (after
// optional leading whitespace), with the `#` and one following space
// stripped, joined with a newline, trimmed. A blank line does not terminate
// the block (it simply contributes nothing); the first line that is neither
// blank nor a comment stops the scan.
String _leadingComment(String yaml) {
  final lines = <String>[];
  for (final rawLine in yaml.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;
    if (!trimmed.startsWith('#')) break;
    var content = trimmed.substring(1);
    if (content.startsWith(' ')) {
      content = content.substring(1);
    }
    lines.add(content);
  }
  return lines.join('\n').trim();
}

bool _isInteractive(List<EditorNode> nodes) => nodes.any((node) =>
    node.interactive == true ||
    node.type == DagNodeKind.hitl ||
    node.type == DagNodeKind.review);

String _runLaneFor(List<EditorNode> nodes) {
  for (final node in nodes) {
    if (node.type != DagNodeKind.start) continue;
    final lane = node.runLane;
    return (lane == null || lane.isEmpty) ? 'main' : lane;
  }
  return 'main';
}

String _generatedSummaryFor(EditorPipelineState state) {
  final kinds = <String>[];
  for (final node in state.nodes) {
    final kind = node.type.name;
    if (!kinds.contains(kind)) kinds.add(kind);
  }
  final bindingProfile =
      (state.bindingProfile == null || state.bindingProfile!.isEmpty)
          ? 'default'
          : state.bindingProfile!;
  return '${countLabel(state.nodes.length, 'node')} (${kinds.join(', ')}) '
      '· binding profile: $bindingProfile';
}

// Builds the read-only topology preview `ListDagRenderer` renders. Node
// identity uses `node.id` (the canonical uuid `EditorEdge.source`/`target`
// resolve against inside the parser), not `node.mapKey` -- a hand-authored
// pipeline that carries an explicit `uuid:` sidecar (e.g.
// `demo/pipelines/agent-dialogue.yaml`) has `mapKey != id`, and edges are
// only ever resolved by `id`, so keying nodes by `mapKey` would render every
// such pipeline as disconnected boxes.
DagSnapshot _topologyFor(EditorPipelineState state) {
  final nodes = state.nodes
      .map((node) => DagNode(
            id: node.id,
            label: node.label ?? node.displayName,
            kind: node.type,
            state: DagNodeState.idle,
            interactive: node.interactive ?? false,
          ))
      .toList(growable: false);
  final edges = state.edges
      .map((edge) => DagEdge(source: edge.source, target: edge.target))
      .toList(growable: false);
  return DagSnapshot(runId: '', nodes: nodes, edges: edges);
}
