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

import '../models/dag_snapshot.dart';

// REQ-UI-113: the offline demo's nested run -- three DAG levels the run
// monitor can step through (top-level -> a scoped-review branch -> a
// sub-validate call inside it), served as scoped `runs.dag` replies with live
// scoped output. Attached to the `demo-scoped-review-fanout` pipeline, whose
// shipped YAML already invokes `scoped-review` once per fan-out branch; the
// third level mirrors the `sub-validate` call that `development.yaml` makes.
const demoNestedRunId = 'demo-run-nested03';
const demoNestedPipelineId = 'demo-scoped-review-fanout';

// `variable_scope` strings follow the engine's `<run_id>/<invocation_key>`
// shape (D-1): one scope per fan-out branch, one nested scope per level.
const demoNestedBranchOneScope = '$demoNestedRunId/review-1';
const demoNestedBranchTwoScope = '$demoNestedRunId/review-2';
const demoNestedDeepScope = '$demoNestedBranchOneScope/validate';

// The node whose live output the demo streams in the deepest sub-pipeline,
// and the id it shares with a parent-level node: the same-id chunk emitted at
// the top-level scope must never appear in the sub-DAG's thread.
const demoNestedStreamingNodeId = 'check';

DagNode _node(
  String id,
  String label,
  DagNodeKind kind,
  DagNodeState state, {
  List<String> scopes = const [],
  String? urgency,
}) =>
    DagNode(
      id: id,
      label: label,
      kind: kind,
      state: state,
      subRunScopes: scopes,
      singleSubRunScope: scopes.length == 1 ? scopes.first : null,
      subRunUrgency: urgency,
    );

DagSnapshot demoNestedDag(String? variableScope) {
  switch (variableScope) {
    case null:
    case demoNestedRunId:
      return DagSnapshot(
        runId: demoNestedRunId,
        nodes: [
          _node('begin', 'Begin', DagNodeKind.start, DagNodeState.completed),
          _node('review', 'Review regions', DagNodeKind.pipeline,
              DagNodeState.running,
              scopes: const [demoNestedBranchOneScope, demoNestedBranchTwoScope],
              urgency: 'running'),
          _node(demoNestedStreamingNodeId, 'Top-level check',
              DagNodeKind.script, DagNodeState.idle),
        ],
        edges: const [
          DagEdge(source: 'begin', target: 'review'),
          DagEdge(source: 'review', target: demoNestedStreamingNodeId),
        ],
      );
    case demoNestedBranchOneScope:
      return DagSnapshot(
        runId: demoNestedBranchOneScope,
        nodes: [
          _node('scan', 'Scan scope', DagNodeKind.script,
              DagNodeState.completed),
          _node('validate', 'Validate findings', DagNodeKind.pipeline,
              DagNodeState.running,
              scopes: const [demoNestedDeepScope], urgency: 'running'),
        ],
        edges: const [DagEdge(source: 'scan', target: 'validate')],
      );
    case demoNestedBranchTwoScope:
      return DagSnapshot(
        runId: demoNestedBranchTwoScope,
        nodes: [
          _node('scan', 'Scan scope', DagNodeKind.script,
              DagNodeState.completed),
          _node('validate', 'Validate findings', DagNodeKind.pipeline,
              DagNodeState.idle),
        ],
        edges: const [DagEdge(source: 'scan', target: 'validate')],
      );
    case demoNestedDeepScope:
      return DagSnapshot(
        runId: demoNestedDeepScope,
        nodes: [
          _node(demoNestedStreamingNodeId, 'Validate checks',
              DagNodeKind.script, DagNodeState.running),
          _node('verdict', 'Verdict', DagNodeKind.script, DagNodeState.idle),
        ],
        edges: const [
          DagEdge(source: demoNestedStreamingNodeId, target: 'verdict'),
        ],
      );
    default:
      throw StateError('scope_not_found');
  }
}

// The scripted live output: each entry is (scope, text). The first line of
// every pair lands in the top-level scope under the SAME node id as the deep
// one, so a monitor that mixed scopes would show it in the sub-DAG.
const demoNestedChunks = <(String, String)>[
  (demoNestedRunId, 'top-level check: waiting for review regions\n'),
  (demoNestedDeepScope, 'validate: loading findings for review-1\n'),
  (demoNestedDeepScope, 'validate: 3 of 5 checks passed\n'),
  (demoNestedDeepScope, 'validate: all 5 checks passed\n'),
];

// The node runs behind the deepest level's streaming node and its same-id
// top-level namesake, so a thread resolves to exactly one of them.
const demoNestedDeepNodeRunId = 'nr-nested-deep-check';
const demoNestedTopNodeRunId = 'nr-nested-top-check';
