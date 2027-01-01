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
import 'app_tokens.dart';
import 'status_palette.dart';

// REQ-UI-095 AC-003: `StatusPalette`'s badge/dot fills (`running`, `failed`,
// the rest) are tuned for use as a small, opaque badge or dot -- not as text.
// The dark ramp's `cancelled` (#484F58) and `skipped` (#6E7681) fills fall
// far below 4.5:1 as text on dark surfaces, which is what the audit flagged.
// `StatusPalette` already carries `*Text` tints, gated against card/surface;
// this extension is the one place a status *word* (as opposed to its badge
// or dot) reads its colour from, so every status-word call site shares one
// formula instead of each reaching into `StatusPalette` and picking a
// role by hand.

/// Status-word text colour lookups, kept in `lib/src/theme/` (rather than
/// beside a widget) because this file is only token lookups with no colour
/// literals of its own -- it stays trivially clean under
/// `design_token_scan_test.dart`'s AC-001 scan.
extension StatusTextTokens on AppTokens {
  /// The text colour for a status *word* rendered for [state] -- as opposed
  /// to [StatusPalette.forState], which is tuned for a badge/dot fill.
  /// Exhaustive over [DagNodeState] (no default arm), matching
  /// [StatusPalette.forState]'s own switch, so a new enum member is a
  /// compile error here rather than a silently-missing mapping.
  Color statusTextForState(DagNodeState state) => switch (state) {
    DagNodeState.running => status.runningText,
    DagNodeState.completed => status.succeededText,
    DagNodeState.failed => status.failedText,
    DagNodeState.hitlNeeded || DagNodeState.incomplete => status.waitingText,
    DagNodeState.recovering => status.recoveringText,
    DagNodeState.paused ||
    DagNodeState.idle ||
    DagNodeState.cancelled ||
    DagNodeState.skipped => colors.textMuted,
  };

  /// The text colour for a status word rendered for a run-status string
  /// (`pipeline_overview_screen.dart`'s key space). Delegates to
  /// [runStatusToState] -- the same mapping [StatusPalette.forRunStatus]
  /// uses -- so the run-status string key space and the [DagNodeState] key
  /// space can never drift apart between the fill and the text colour.
  Color statusTextForRunStatus(String runStatus) =>
      statusTextForState(runStatusToState(runStatus));
}
