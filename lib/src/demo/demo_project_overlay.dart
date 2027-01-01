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
import '../models/node_overlay.dart';

// REQ-UI-119: the offline demo's project overlay. The reference pack pipeline
// `example-project-overlay` declares no `mcp_servers` or `tools`; the demo
// project's overlay file supplies them, and the monitor and the editor both
// mark the nodes it changed. The values mirror what the real server sends for
// the pack's own overlay fixture (ui/integration_test/fixtures/overlay_wire.json),
// so the demo and a live server show the same marker.

const demoProjectOverlayPipelineId = 'demo-example-project-overlay';
const demoProjectOverlayPipelineConfig =
    'reference:pipelines/example-project-overlay.yaml';

const _overlayFile = '.artalized/overlays/reference/example-project-overlay.yaml';

const _pipelineMcpServers = OverlayFieldChange(
  field: 'mcp_servers',
  entry: 'mcp_servers',
  isNodeLevel: false,
  base: null,
  effective: ['reference-tools'],
);

const _stepOverlay = NodeOverlay(
  file: _overlayFile,
  changes: [
    _pipelineMcpServers,
    OverlayFieldChange(
      field: 'tools',
      entry: 'tools',
      isNodeLevel: false,
      base: null,
      effective: ['Read', 'Grep'],
    ),
  ],
);

// `override` shows a node-level entry beating the pipeline-level one.
const _overrideOverlay = NodeOverlay(
  file: _overlayFile,
  changes: [
    _pipelineMcpServers,
    OverlayFieldChange(
      field: 'tools',
      entry: 'nodes.override.tools',
      isNodeLevel: true,
      base: null,
      effective: ['Read'],
    ),
  ],
);

// What the editor's pipeline read reports for the overlay on disk.
const Map<String, NodeOverlay> demoProjectOverlayNodeOverlays = {
  'step': _stepOverlay,
  'override': _overrideOverlay,
};

// The DAG of a run of that pipeline: `begin` carries no marker.
DagSnapshot demoProjectOverlayDag(String runId) => DagSnapshot(
      runId: runId,
      nodes: const [
        DagNode(
          id: 'begin',
          label: 'begin',
          kind: DagNodeKind.start,
          state: DagNodeState.completed,
        ),
        DagNode(
          id: 'step',
          label: 'step',
          kind: DagNodeKind.agent,
          state: DagNodeState.completed,
          resource: 'example-analyse',
          overlay: _stepOverlay,
        ),
        DagNode(
          id: 'override',
          label: 'override',
          kind: DagNodeKind.agent,
          state: DagNodeState.completed,
          resource: 'example-analyse',
          overlay: _overrideOverlay,
        ),
      ],
      edges: const [
        DagEdge(source: 'begin', target: 'step'),
        DagEdge(source: 'step', target: 'override'),
      ],
    );
