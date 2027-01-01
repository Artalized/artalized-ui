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
import '../../theme/app_tokens.dart';
import '../../widgets/section_header.dart';
import 'monitor_detail_sections.dart';

// REQ-BUG-021 AC-002: a node inside a fan-out branch executes once per item,
// so its card shows the aggregate status and this section lists each item's
// execution -- labelled with the item key -- and opens one of them to show its
// status, timing and output. The timing and output come from the `runs.get`
// maps the controller already holds, indexed by the execution's branch-
// qualified storage key (`DagItemRun.nodeId`), so nothing is fetched here.
class InspectorItemRunsSection extends StatefulWidget {
  const InspectorItemRunsSection({
    super.key,
    required this.node,
    required this.details,
    required this.outputs,
  });

  final DagNode node;
  final Map<String, NodeRunDetail> details;
  final Map<String, NodeOutput> outputs;

  static const sectionKey = Key('monitor-node-item-runs');
  static Key rowKey(String itemKey) => Key('monitor-item-run-$itemKey');
  static const detailKey = Key('monitor-item-run-detail');

  @override
  State<InspectorItemRunsSection> createState() =>
      _InspectorItemRunsSectionState();
}

class _InspectorItemRunsSectionState extends State<InspectorItemRunsSection> {
  String? _openNodeRunId;

  static String _stateLabel(DagNodeState state) => switch (state) {
    DagNodeState.hitlNeeded => 'waiting for input',
    DagNodeState.idle => 'pending',
    _ => state.name,
  };

  DagItemRun? get _openRun {
    for (final run in widget.node.itemRuns) {
      if (run.nodeRunId == _openNodeRunId) return run;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final open = _openRun;
    return Column(
      key: InspectorItemRunsSection.sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(title: 'Executions per item'),
        const SizedBox(height: AppSpacing.sm),
        for (final run in widget.node.itemRuns)
          ListTile(
            key: InspectorItemRunsSection.rowKey(run.itemKey),
            dense: true,
            contentPadding: EdgeInsets.zero,
            selected: run.nodeRunId == _openNodeRunId,
            title: Text(run.itemKey),
            subtitle: Text(
              run.elapsedSeconds != null && run.state != DagNodeState.skipped
                  ? '${_stateLabel(run.state)} · '
                        '${run.elapsedSeconds!.toStringAsFixed(1)}s'
                  : _stateLabel(run.state),
            ),
            onTap: () => setState(() {
              _openNodeRunId = run.nodeRunId == _openNodeRunId
                  ? null
                  : run.nodeRunId;
            }),
          ),
        if (open != null) ...[
          const Divider(height: 24),
          _buildDetail(context, open),
        ],
      ],
    );
  }

  Widget _buildDetail(BuildContext context, DagItemRun run) {
    final detail = widget.details[run.nodeId];
    final output = widget.outputs[run.nodeId];
    final started = detail?.startedAt;
    final ended = detail?.endedAt;
    return Column(
      key: InspectorItemRunsSection.detailKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        MonitorDetailSections.kvRow(context, 'Item', run.itemKey),
        MonitorDetailSections.kvRow(context, 'Status', _stateLabel(run.state)),
        MonitorDetailSections.kvRow(
          context,
          'Started',
          started != null && started.isNotEmpty
              ? MonitorDetailSections.humanTime(started)
              : 'not started',
        ),
        MonitorDetailSections.kvRow(
          context,
          'Ended',
          ended != null && ended.isNotEmpty
              ? MonitorDetailSections.humanTime(ended)
              : 'not ended',
        ),
        if (run.failureReason != null)
          MonitorDetailSections.kvRow(context, 'Failure', run.failureReason!),
        const SizedBox(height: AppSpacing.sm),
        if (output != null)
          MonitorDetailSections.buildOutputBody(context, output, '')
        else
          Text(
            run.state == DagNodeState.skipped
                ? 'Skipped for this item: its edge condition did not hold.'
                : 'No output recorded for this execution.',
          ),
      ],
    );
  }
}
