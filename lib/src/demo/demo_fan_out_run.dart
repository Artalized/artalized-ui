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
import '../models/node_output.dart';
import '../models/node_run_detail.dart';

// REQ-BUG-021: the offline demo's fan-out run -- a completed run whose interior
// nodes (draft, check, fix, record) executed once per fan-out item. Each
// interior node carries one execution per item, so the run view shows its real
// status across the items and opens one item's execution (status, timing,
// output), exactly as against a real server. Served as the completed run of
// the `demo-fan-out-item-runs` pipeline.
//
// `fix` is gated on `check` refusing a draft, so it ran for one item (French)
// and was skipped for the other two: the node reads `completed`, and the two
// skipped items say why they have no output. Mirrors
// demo/pipelines/fan-out-item-runs.yaml.
const demoFanOutPipelineId = 'demo-fan-out-item-runs';
const demoFanOutPipelineConfig = '.artalized/pipelines/fan-out-item-runs.yaml';
const demoFanOutRunId = 'demo-run-itemruns01';
const demoFanOutFanOutId = 'by_language';

const _demoFanOutItems = ['en', 'fr', 'de'];

String _storageKey(String nodeId, int index) =>
    '$demoFanOutFanOutId.branches.$index.nodes.$nodeId';

DagItemRun _execution(
  String nodeId,
  int index,
  DagNodeState state, {
  double? elapsedSeconds,
}) => DagItemRun(
  nodeRunId: 'demo-fanout-$nodeId-$index',
  nodeId: _storageKey(nodeId, index),
  itemKey: '$demoFanOutFanOutId/$index',
  state: state,
  elapsedSeconds: elapsedSeconds,
);

List<DagItemRun> _executions(
  String nodeId,
  DagNodeState Function(int index) stateOf,
  double secondsPerItem,
) => [
  for (var index = 0; index < _demoFanOutItems.length; index++)
    _execution(
      nodeId,
      index,
      stateOf(index),
      elapsedSeconds: stateOf(index) == DagNodeState.skipped
          ? 0.0
          : secondsPerItem + index,
    ),
];

DagNode _interior(
  String id,
  String label,
  DagNodeKind kind,
  List<DagItemRun> executions,
) => DagNode(
  id: id,
  label: label,
  kind: kind,
  state: DagItemRun.aggregateState(executions),
  elapsedSeconds: DagItemRun.totalElapsedSeconds(executions),
  itemRuns: executions,
);

DagSnapshot demoFanOutDag() => DagSnapshot(
  runId: demoFanOutRunId,
  nodes: [
    const DagNode(
      id: 'begin',
      label: 'Begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    const DagNode(
      id: demoFanOutFanOutId,
      label: 'By language',
      kind: DagNodeKind.fanOut,
      state: DagNodeState.completed,
    ),
    _interior(
      'draft',
      'Draft',
      DagNodeKind.script,
      _executions('draft', (_) => DagNodeState.completed, 1.2),
    ),
    _interior(
      'check',
      'Check',
      DagNodeKind.script,
      _executions('check', (_) => DagNodeState.completed, 0.4),
    ),
    _interior(
      'fix',
      'Fix',
      DagNodeKind.script,
      _executions(
        'fix',
        (index) => index == 1 ? DagNodeState.completed : DagNodeState.skipped,
        3.1,
      ),
    ),
    _interior(
      'record',
      'Record',
      DagNodeKind.script,
      _executions('record', (_) => DagNodeState.completed, 0.2),
    ),
    const DagNode(
      id: 'sync',
      label: 'Sync',
      kind: DagNodeKind.merge,
      state: DagNodeState.completed,
    ),
    const DagNode(
      id: 'report',
      label: 'Report',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
    ),
  ],
  edges: const [
    DagEdge(source: 'begin', target: demoFanOutFanOutId),
    DagEdge(source: demoFanOutFanOutId, target: 'draft'),
    DagEdge(source: 'draft', target: 'check'),
    DagEdge(
      source: 'check',
      target: 'fix',
      kind: DagEdgeKind.conditional,
      when: "nodes.check.verdict == 'refused'",
    ),
    DagEdge(source: 'check', target: 'record'),
    DagEdge(source: 'fix', target: 'record'),
    DagEdge(source: 'record', target: 'sync'),
    DagEdge(source: 'sync', target: 'report'),
  ],
);

// `runs.get` outputs, indexed by the execution's branch-qualified storage key.
Map<String, NodeOutput> demoFanOutNodeOutputs() => {
  for (var index = 0; index < _demoFanOutItems.length; index++) ...{
    _storageKey('draft', index): ScriptNodeOutput(
      stdout: 'drafted the ${_demoFanOutItems[index]} version',
      stderr: '',
    ),
    _storageKey('check', index): ScriptNodeOutput(
      stdout: index == 1 ? 'refused' : 'accepted',
      stderr: index == 1 ? 'unit "tasse" is not metric' : '',
      routedChannel: index == 1 ? 'refused' : 'accepted',
    ),
  },
  for (var index = 0; index < _demoFanOutItems.length; index++)
    _storageKey('record', index): ScriptNodeOutput(
      stdout: 'recorded',
      stderr: '',
    ),
  _storageKey('fix', 1): ScriptNodeOutput(
    stdout: 'rewrote the fr version using metric units',
    stderr: '',
  ),
};

// `runs.get` timing per execution, indexed like [demoFanOutNodeOutputs].
Map<String, NodeRunDetail> demoFanOutNodeRunDetails() => {
  for (final node in demoFanOutDag().nodes)
    for (final execution in node.itemRuns)
      execution.nodeId: NodeRunDetail(
        status: execution.state.name,
        startedAt: '2026-04-01T10:00:00Z',
        endedAt: execution.state == DagNodeState.skipped
            ? '2026-04-01T10:00:00Z'
            : '2026-04-01T10:00:05Z',
      ),
};
