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
import '../models/pipeline.dart';

// REQ-UI-131: the offline demo's grouped run -- a run in progress of the
// reference pack's `example-group` pipeline. `Build` is done, `Release` is open
// because `package` runs in it, and its nested group `Publish` was skipped,
// which skipped `announce` after it too.
const demoGroupedPipelineId = 'demo-example-group';
const demoGroupedRunId = 'demo-run-grouped1';

const demoGroupedPipeline = Pipeline(
  id: demoGroupedPipelineId,
  pipelineConfig: 'reference:pipelines/example-group.yaml',
  status: 'registered',
  pack: 'artalized/reference',
  declaredBindingProfile: 'mock',
);

const demoGroupedDag = DagSnapshot(
  runId: demoGroupedRunId,
  nodes: [
    DagNode(
      id: 'begin',
      label: 'begin',
      kind: DagNodeKind.start,
      state: DagNodeState.completed,
    ),
    DagNode(
      id: 'compile',
      label: 'compile',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      group: 'Build',
    ),
    DagNode(
      id: 'check',
      label: 'check',
      kind: DagNodeKind.script,
      state: DagNodeState.completed,
      group: 'Build',
    ),
    DagNode(
      id: 'package',
      label: 'package',
      kind: DagNodeKind.script,
      state: DagNodeState.running,
      group: 'Release',
    ),
    DagNode(
      id: 'sign',
      label: 'sign',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
      group: 'Publish',
    ),
    DagNode(
      id: 'upload',
      label: 'upload',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
      group: 'Publish',
    ),
    DagNode(
      id: 'announce',
      label: 'announce',
      kind: DagNodeKind.script,
      state: DagNodeState.skipped,
      group: 'Release',
    ),
    DagNode(
      id: 'report',
      label: 'report',
      kind: DagNodeKind.script,
      state: DagNodeState.idle,
    ),
  ],
  edges: [
    DagEdge(source: 'begin', target: 'compile'),
    DagEdge(source: 'compile', target: 'check'),
    DagEdge(source: 'check', target: 'package'),
    DagEdge(
      source: 'check',
      target: 'sign',
      kind: DagEdgeKind.conditional,
      when: "nodes.check.publish == 'yes'",
    ),
    DagEdge(source: 'sign', target: 'upload'),
    DagEdge(source: 'upload', target: 'announce'),
    DagEdge(source: 'package', target: 'report'),
    DagEdge(source: 'announce', target: 'report'),
  ],
  groups: {'Build': null, 'Release': null, 'Publish': 'Release'},
);

// The YAML of `packs/reference/pipelines/example-group.yaml`, so the offline
// editor serves the construct.
const demoGroupedPipelineYaml = '''
pipeline:
  id: example-group
  pack: artalized/reference
  user_invocable: true
  description: 'Reference example: nodes in named groups, one group nested in another.'
  keywords:
    - reference
    - example
    - group
    - nested
  binding_profile: mock

  groups:
    Publish:
      parent: Release

  nodes:
    begin:
      uuid: 8ddafbbe-df82-4a1e-83ac-af6eda0080cd
      type: start
      run_lane: main

    compile:
      uuid: a93324df-e734-4d02-b220-8b13ebafa96f
      type: script
      group: Build
      script: echo "[example-group] compile"
      outputs:
        output: "stdout"
      input:
        upstream_output: "\${nodes.begin.output}"

    check:
      uuid: 89d6263d-946d-45bd-be80-1113b2d19101
      type: script
      group: Build
      script: echo no
      outputs:
        publish: "stdout"
      input:
        upstream_output: "\${nodes.compile.output}"

    package:
      uuid: ba758731-70dc-406f-b850-ddea07073532
      type: script
      group: Release
      script: echo "[example-group] package"
      outputs:
        output: "stdout"
      input:
        publish: "\${nodes.check.publish}"

    sign:
      uuid: 6dd22d1d-4292-4e32-a030-f19664eaeb32
      type: script
      group: Publish
      script: echo "[example-group] sign -- runs only when check reports yes"
      outputs:
        output: "stdout"
      input:
        publish:
          from: "\${nodes.check.publish}"
          when: "nodes.check.publish == 'yes'"

    upload:
      uuid: 9afc8341-bc52-46a9-802a-7051c39a64c0
      type: script
      group: Publish
      script: echo "[example-group] upload"
      outputs:
        output: "stdout"
      input:
        previous:
          from: "\${nodes.sign.output}"
          required: true

    announce:
      uuid: 9a0adb46-c92d-4d05-a572-18572790afc3
      type: script
      group: Release
      script: echo "[example-group] announce"
      outputs:
        output: "stdout"
      input:
        previous:
          from: "\${nodes.upload.output}"
          required: true

    report:
      uuid: ee97a2d3-2359-4cb3-9b97-cecc81e10e8c
      type: script
      result: true
      script: echo "[example-group] report -- runs whether or not the release was published"
      input:
        after_package: "\${nodes.package.output}"
        after_announce: "\${nodes.announce.output}"
''';
