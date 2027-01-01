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

import '../models/dag_snapshot.dart';

// REQ-PLATFORM-053: the offline demo's skill-to-pipeline run, paused at the
// nested pipeline improver's closing review gate. The gate is the demo
// scenario's one interaction point: the generator is scripted on the mock
// binding and asks nothing. Three DAG levels, as the shipped YAML nests them:
// the demo wrapper -> skill-to-pipeline -> pipeline-improver.
const demoSkillToPipelineId = 'demo-skill-to-pipeline-example';
const demoSkillToPipelineRunId = 'demo-run-skill001';
const demoSkillToPipelineScope = '$demoSkillToPipelineRunId/vet';
const demoSkillImproverScope = '$demoSkillToPipelineScope/improve';
const demoSkillGateNodeId = 'gate';
const demoSkillGateNodeRunId = 'nr-demo-skill-gate';
const demoSkillGateLabel = "Review the improver's proposed changes";
const demoSkillGatePromptText =
    "Review requested for the output of node 'report'";

DagSnapshot _chain(String runId, List<DagNode> nodes) => DagSnapshot(
      runId: runId,
      nodes: nodes,
      edges: [
        for (var index = 1; index < nodes.length; index++)
          DagEdge(source: nodes[index - 1].id, target: nodes[index].id),
      ],
    );

DagNode _node(
  String id,
  String label,
  DagNodeKind kind, {
  DagNodeState state = DagNodeState.completed,
  String? scope,
}) =>
    DagNode(
      id: id,
      label: label,
      kind: kind,
      state: state,
      subRunScopes: scope == null ? const [] : [scope],
      singleSubRunScope: scope,
      subRunUrgency: scope == null ? null : 'hitl_needed',
    );

/// The DAG of [variableScope]; null or the run id is the wrapper's own.
DagSnapshot demoSkillToPipelineDag(String? variableScope) {
  switch (variableScope) {
    case null:
    case demoSkillToPipelineRunId:
      return _chain(demoSkillToPipelineRunId, [
        _node('begin', 'Begin', DagNodeKind.start),
        _node(
          'vet',
          'Generate and vet a pipeline from the demo skill',
          DagNodeKind.pipeline,
          state: DagNodeState.running,
          scope: demoSkillToPipelineScope,
        ),
      ]);
    case demoSkillToPipelineScope:
      return _chain(demoSkillToPipelineScope, [
        _node('begin', 'Begin', DagNodeKind.start),
        _node('validate', 'Validate the skill and the exercises',
            DagNodeKind.script),
        _node('generate', 'Design the pipeline from the skill',
            DagNodeKind.agent),
        _node('stage', 'Place the exercises and synthesize the baseline',
            DagNodeKind.script),
        _node(
          'improve',
          'Measure and improve against the baseline',
          DagNodeKind.pipeline,
          state: DagNodeState.running,
          scope: demoSkillImproverScope,
        ),
        _node('report', 'Render the comparison with the skill baseline',
            DagNodeKind.script,
            state: DagNodeState.idle),
      ]);
    case demoSkillImproverScope:
      return _chain(demoSkillImproverScope, [
        _node('begin', 'Begin', DagNodeKind.start),
        _node('validate', 'Validate inputs and stage the improver session',
            DagNodeKind.script),
        _node('baseline', 'Measure (or reuse a cached) baseline',
            DagNodeKind.script),
        _node('context', "Derive the next propose call's mode and history",
            DagNodeKind.script),
        _node('propose', 'Propose one change', DagNodeKind.agent),
        _node('apply_proposal',
            'Apply the proposed edit to the scratch pipeline',
            DagNodeKind.script),
        _node('measure', 'Measure the proposed change', DagNodeKind.script),
        _node('evaluate_prepare',
            'Bundle behaviour evidence for the blind evaluation',
            DagNodeKind.script),
        _node('evaluate', "Blind evaluation of the variant's behaviour",
            DagNodeKind.agent),
        _node('decide', 'Keep or revert; advance the iteration/budget counters',
            DagNodeKind.script),
        _node('report', 'Render the closing report and save findings',
            DagNodeKind.script),
        _node(demoSkillGateNodeId, demoSkillGateLabel, DagNodeKind.review,
            state: DagNodeState.hitlNeeded),
        _node('apply', 'Apply the reviewed changes on approval only',
            DagNodeKind.script,
            state: DagNodeState.idle),
      ]);
    default:
      throw StateError('scope_not_found');
  }
}

// The gate's `review` content block, the shape the server serves: the
// improver's closing report, abridged from a mock-binding run of the demo.
final demoSkillGateReviewBlocks = <dynamic>[
  {
    'type': 'review',
    'producer_node_id': 'report',
    'in_band_output': jsonEncode({
      'report': 'Stop reason: iteration cap reached\n\n'
          '| Iteration | Category | Summary | Verdict |\n'
          '| --- | --- | --- | --- |\n'
          '| 1 | rulebook | R1: add missing label to node target_node '
          '| kept |\n\n'
          'rulebook median -- baseline: 2, final: 1\n\n'
          '## Cumulative diff\n\n'
          '```diff\n'
          '       outputs:\n'
          '         output: stdout\n'
          '+      label: Target Node\n'
          '```\n',
    }),
    'out_of_band_paths': <String>[],
    'in_band': true,
    'output_schema': {
      'report': {'type': 'string', 'required': true},
    },
  },
];

/// The nodes an approval completes, in order, each with its scope.
const demoSkillNodesAfterApproval = <(String, String)>[
  (demoSkillGateNodeId, demoSkillImproverScope),
  ('apply', demoSkillImproverScope),
  ('improve', demoSkillToPipelineScope),
  ('report', demoSkillToPipelineScope),
  ('vet', demoSkillToPipelineRunId),
];
