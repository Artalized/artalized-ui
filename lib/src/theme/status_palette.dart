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

import 'package:flutter/material.dart';

import '../models/dag_snapshot.dart';
import 'house_style.g.dart';

export 'house_style.g.dart' show StatusPalette;

// The single run-state palette required by REQ-UI-081 AC-003. Before this
// file, four independent mappings computed a run-state colour:
// `DagNodeWidget._stateBadge` (dag_node_widget.dart), `_stateColor`
// (editor_dag_canvas.dart), `_statusColor` (pipeline_overview_screen.dart,
// keyed on the run-status string rather than DagNodeState), and the
// incident-row `scheme.primary`/`scheme.error` pair duplicated in
// incidents_screen.dart and pipeline_monitor_screen.dart. G3/G4 migrate all
// four call sites onto [StatusPalette.forState] / [StatusPalette.forRunStatus]
// so one enum value always renders as one colour everywhere.
//
// The colours are generated from `house-style/tokens.json` (REQ-UI-137); this
// file maps the client's run states onto them.
extension StatusLookup on StatusPalette {
  /// Pending (`DagNodeState.idle`) renders hollow: no fill, only
  /// [pendingBorder] as a stroke.
  Color get pending => Colors.transparent;

  /// The palette colour for [state]. Total over [DagNodeState] — an
  /// exhaustive switch with no default arm, so a new enum member is a
  /// compile error here rather than a silently-missing badge.
  Color forState(DagNodeState state) => switch (state) {
    DagNodeState.idle => pending,
    DagNodeState.running => running,
    DagNodeState.hitlNeeded => waitingForHuman,
    DagNodeState.completed => succeeded,
    DagNodeState.failed => failed,
    DagNodeState.paused => paused,
    DagNodeState.cancelled => cancelled,
    DagNodeState.skipped => skipped,
    // REQ-PIPELINE-112: a run that ran clean but did not deliver reads as
    // "needs attention" -- the amber of a held run, neither the green of a
    // delivered one nor the red of an errored one.
    DagNodeState.incomplete => waitingForHuman,
    DagNodeState.recovering => recovering,
  };

  /// The palette colour for a run-status string
  /// (`pipeline_overview_screen.dart`'s key space: `'failed'`, `'completed'`,
  /// `'running'`, `'retrying'`, `'registered'`, plus `'pending'`,
  /// `'cancelled'`, `'skipped'`, `'hitl_needed'`). Implemented by mapping
  /// onto [DagNodeState] and delegating to [forState] so the run-status
  /// string key space and the [DagNodeState] key space can never drift
  /// apart.
  Color forRunStatus(String status) => forState(runStatusToState(status));

  /// The badge icon for [state], kept beside its colour rather than
  /// re-derived per call site.
  IconData iconForState(DagNodeState state) => switch (state) {
    DagNodeState.idle => AppIcons.pending,
    DagNodeState.running => AppStatusIcons.running,
    DagNodeState.hitlNeeded => AppStatusIcons.waitingForHuman,
    DagNodeState.completed => AppIcons.succeeded,
    DagNodeState.failed => AppIcons.failed,
    DagNodeState.paused => AppStatusIcons.paused,
    DagNodeState.cancelled => AppStatusIcons.cancelled,
    DagNodeState.skipped => AppStatusIcons.skipped,
    DagNodeState.incomplete => AppStatusIcons.incomplete,
    DagNodeState.recovering => AppStatusIcons.recovering,
  };
}

/// The single run-status-string-to-[DagNodeState] mapping (REQ-UI-095
/// AC-003): [StatusPalette.forRunStatus] and `AppTokens.statusTextForRunStatus`
/// (status_text.dart) both delegate to this rather than each defining their
/// own key space, so the two can never drift apart.
DagNodeState runStatusToState(String status) => switch (status) {
  'running' || 'retrying' => DagNodeState.running,
  'hitl_needed' => DagNodeState.hitlNeeded,
  'completed' => DagNodeState.completed,
  'failed' => DagNodeState.failed,
  'cancelled' => DagNodeState.cancelled,
  'incomplete' => DagNodeState.incomplete,
  'skipped' => DagNodeState.skipped,
  'recovering' => DagNodeState.recovering,
  // 'registered' (a run not yet started) and 'pending', plus any other
  // key not in the known set, fall back to idle/pending — the same
  // "unknown maps to idle" convention DagNodeState.fromJson uses.
  'pending' || 'registered' || _ => DagNodeState.idle,
};
