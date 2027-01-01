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
import '../models/project.dart';

// REQ-UI-098 AC-001/AC-002: the single status-label mapping. Before this
// file, at least four call sites computed their own status word --
// `DagNodeWidget._stateLabel`, `EditorDagCanvas._stateLabel`,
// `AppTooltips...lastRunStatus`, and raw `run.status` / `node.state.name`
// interpolations in list rows -- and disagreed on wording (e.g. hitlNeeded
// read as 'waiting' in one place and 'pending input' in another). All call
// sites now route through [nodeStateLabel] / [runStatusLabel] instead.

/// Human label for a [DagNodeState], exhaustive over every enum value so a
/// future state addition fails to compile here rather than silently falling
/// through to a raw enum name at some call site.
String nodeStateLabel(DagNodeState state) => switch (state) {
  DagNodeState.idle => 'Pending',
  DagNodeState.running => 'Running',
  DagNodeState.hitlNeeded => 'Waiting for you',
  DagNodeState.completed => 'Succeeded',
  DagNodeState.failed => 'Failed',
  DagNodeState.paused => 'Paused',
  DagNodeState.cancelled => 'Cancelled',
  DagNodeState.skipped => 'Skipped',
  DagNodeState.incomplete => 'Incomplete',
  DagNodeState.recovering => 'Recovering',
};

/// The engine run status of a run paused on human input. Surfaces that must
/// pass this status to a run row (the sidebar's Needs you rows) use this
/// instead of repeating the raw token.
const hitlNeededRunStatus = 'hitl_needed';

/// Human label for a raw engine run/node-run status string. Known keys
/// mirror the state space [DagNodeState] normalises onto (via
/// `StatusPalette._runStatusToState`) so text and colour never drift, but
/// `retrying` and `registered` keep their own distinct words rather than
/// collapsing onto `running`/`idle`'s label.
String runStatusLabel(String status) => switch (status) {
  'pending' => 'Pending',
  'registered' => 'Not started',
  'running' => 'Running',
  'retrying' => 'Retrying',
  'hitl_needed' => 'Waiting for you',
  'completed' || 'succeeded' => 'Succeeded',
  'failed' => 'Failed',
  'paused' => 'Paused',
  'cancelled' => 'Cancelled',
  'skipped' => 'Skipped',
  'incomplete' => 'Incomplete',
  'recovering' => 'Recovering',
  _ => _humanizeUnknown(status),
};

/// Human label for the status the server derives for a project (REQ-UI-135).
String projectStatusLabel(String status) => switch (status) {
  Project.statusPipelineRunning => 'Pipeline running',
  Project.statusOrphaned => 'Workspace folder missing',
  _ => _humanizeUnknown(status),
};

/// Fallback for an unrecognised status key: underscores become spaces and
/// the first letter is upper-cased, so an unmapped engine status never
/// reaches the screen as raw snake_case.
String _humanizeUnknown(String status) {
  final spaced = status.replaceAll('_', ' ');
  if (spaced.isEmpty) {
    return spaced;
  }
  return spaced[0].toUpperCase() + spaced.substring(1);
}
