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

import '../../models/dag_snapshot.dart';
import '../../models/node_output.dart';
import '../../models/node_run_detail.dart';
import 'monitor_detail_sections.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-083 AC-002: the inspector's Output tab -- the existing REQ-UI-036
// Failure Detail (minus the incident block, which is now its own Incidents
// tab -- see inspector_incidents_tab.dart) and Output Preview sub-sections,
// moved here unchanged in content, gating and keys.
//
// This is deliberately the tabbed inspector's initial active tab for a
// non-HITL node (see monitor_inspector.dart): before this task, a selected
// node's captured/live output was visible the instant it was selected, with
// no extra click -- the existing integration suite (pipeline_monitor_test.dart
// in particular) asserts exactly that. Tabbing the inspector must not regress
// it, so Output opens by default rather than Overview.
class InspectorOutputTab extends StatelessWidget {
  const InspectorOutputTab({
    super.key,
    required this.node,
    required this.detail,
    required this.output,
    required this.liveOutput,
  });

  final DagNode node;
  final NodeRunDetail? detail;
  final NodeOutput? output;
  final String liveOutput;

  @override
  Widget build(BuildContext context) {
    final sections = <Widget>[];
    // REQ-UI-114 AC-003: a node under Agent Watchdog recovery shows the
    // original failure and the recovery attempt counter while it recovers.
    if (node.isRecovering) {
      sections
        ..add(MonitorDetailSections.buildRecoveringSection(context, node))
        ..add(const SizedBox(height: AppSpacing.xl));
    }
    // AC-005: Failure Detail -- only when the node ended in `failed`.
    if (node.state == DagNodeState.failed) {
      sections
        ..add(
          MonitorDetailSections.buildFailureDetailSection(
            context,
            node,
            output,
            detail,
          ),
        )
        ..add(const SizedBox(height: AppSpacing.xl));
    }
    // AC-007: Output Preview -- always present; preserves the existing
    // "No output recorded for this node." empty state scoped to this
    // sub-section.
    sections.add(
      MonitorDetailSections.buildOutputPreviewSection(
        context,
        node,
        output,
        liveOutput,
      ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: sections,
      ),
    );
  }
}
