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

// REQ-UI-116: the offline demo's Agent Watchdog repair run -- a failed run of
// the `example-watchdog-repair` reference pipeline whose `deploy` node carries
// one repair run (the watchdog's bound repair pipeline). Selecting `deploy`
// shows the repair-run badge, the scope bar's "Open Agent Watchdog repair run"
// action and the detail panel's repair-runs section; opening it steps into the
// repair pipeline's own two nodes, `begin` and `patch`, mirroring
// packs/reference/pipelines/example-watchdog-patch.yaml.
const demoWatchdogRepairPipelineId = 'demo-example-watchdog-repair';
const demoWatchdogRepairRunId = 'demo-run-wdrep001';

// `variable_scope` follows the engine's `<run_id>/<failed storage key>` plus
// the recovery suffix, `_2` and on for later attempts.
const demoWatchdogRepairScope =
    '$demoWatchdogRepairRunId/deploy__agent_watchdog_recovery';

DagSnapshot demoWatchdogRepairDag(String? variableScope) {
  switch (variableScope) {
    case null:
    case demoWatchdogRepairRunId:
      return const DagSnapshot(
        runId: demoWatchdogRepairRunId,
        nodes: [
          DagNode(
            id: 'main',
            label: 'Main',
            kind: DagNodeKind.start,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'deploy',
            label: 'Deploy',
            kind: DagNodeKind.script,
            state: DagNodeState.failed,
            resource: 'flaky-deploy.sh',
            failureReason: 'deploy: target host refused the release (exit 1)',
            elapsedSeconds: 3.1,
            repairRuns: [
              DagRepairRun(scope: demoWatchdogRepairScope, attempt: 1),
            ],
          ),
          DagNode(
            id: 'announce',
            label: 'Announce',
            kind: DagNodeKind.script,
            state: DagNodeState.idle,
            resource: 'announce.sh',
          ),
        ],
        edges: [
          DagEdge(source: 'main', target: 'deploy'),
          DagEdge(source: 'deploy', target: 'announce'),
        ],
      );
    case demoWatchdogRepairScope:
      return const DagSnapshot(
        runId: demoWatchdogRepairScope,
        nodes: [
          DagNode(
            id: 'begin',
            label: 'Begin',
            kind: DagNodeKind.start,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'patch',
            label: 'Publish a patched copy of the failed node\'s script',
            kind: DagNodeKind.script,
            state: DagNodeState.completed,
            elapsedSeconds: 0.4,
          ),
        ],
        edges: [DagEdge(source: 'begin', target: 'patch')],
      );
    default:
      throw StateError('scope_not_found');
  }
}
