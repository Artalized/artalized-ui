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
import '../../monitor/pipeline_monitor_api_service.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../threads/node_thread_controller.dart';
import '../../threads/node_thread_view.dart';

// REQ-UI-083 AC-002/AC-006: the inspector's Thread tab. Hosts the existing
// unified `NodeThreadView` (REQ-UI-050 AC-020) for a HITL-capable node,
// preserving today's gating exactly. A non-HITL node renders a plain
// placeholder instead -- the tab always exists (the inspector is fixed at
// five tabs), but only a HITL-capable node has a thread to show.
class InspectorThreadTab extends StatelessWidget {
  const InspectorThreadTab({
    super.key,
    required this.controller,
    required this.service,
    required this.node,
    required this.runId,
  });

  final PipelineMonitorController controller;
  final PipelineMonitorApiService? service;
  final DagNode node;
  final String runId;

  // REQ-UI-058 bug-008: a node is HITL-capable when it is a dedicated
  // `kind: hitl` gate or an `interactive: true` script/agent node.
  // `requiresHitl` is a defensive catch-all for any node currently paused
  // for input.
  static bool isHitlCapable(DagNode node) =>
      node.kind == DagNodeKind.hitl || node.interactive || node.requiresHitl;

  @override
  Widget build(BuildContext context) {
    final svc = service;
    if (!isHitlCapable(node) || svc == null) {
      return const Center(
        child: Text('This node has no interactive thread.'),
      );
    }
    // REQ-UI-096 AC2/AC3: the reply composer is the last stop of an answer
    // request for this node -- it focuses its input, then ends the request.
    final answerRequest = controller.answerRequest;
    final focusRequest =
        answerRequest != null && answerRequest.nodeId == node.id
            ? answerRequest.sequence
            : null;
    return NodeThreadView(
      key: ValueKey('node-thread-$runId-${controller.activeScope}-${node.id}'),
      focusInputRequest: focusRequest,
      onFocusInputRequestHandled: controller.completeAnswerRequest,
      runId: runId,
      variableScope: controller.isInSubPipeline ? controller.activeScope : null,
      nodeId: node.id,
      monitorService: svc,
      initialStatus: _statusFor(node.state),
      initialPending: controller.hitlPendingItems[node.id],
      // REQ-UI-058 bug-008: label the prompt turn by the node's actual kind
      // (Approval / Script / Agent) instead of hardcoding "Agent".
      promptRole: _promptRoleFor(node),
      manageSubscription: false,
      // REQ-UI-033 AC-004 / REQ-PIPELINE-059 AC-003: see DagNode.showsTranscript
      // / .separatesReasoning for the shared gating rule (kept consistent
      // with thread_list_drawer.dart).
      showTranscript: node.showsTranscript,
      separateReasoning: node.separatesReasoning,
    );
  }

  static NodeRunStatus _statusFor(DagNodeState state) => switch (state) {
        DagNodeState.hitlNeeded => NodeRunStatus.hitlNeeded,
        DagNodeState.completed => NodeRunStatus.succeeded,
        DagNodeState.failed => NodeRunStatus.failed,
        // REQ-UI-058 bug-008: a skipped (bypassed) node is terminal -- never
        // awaiting input -- so if a thread view is ever mounted for one it
        // opens read-only and refuses to adopt a stale `hitl.pending`.
        DagNodeState.skipped => NodeRunStatus.succeeded,
        _ => NodeRunStatus.running,
      };

  static String _promptRoleFor(DagNode node) => switch (node.kind) {
        DagNodeKind.hitl => 'Approval',
        DagNodeKind.review => 'Review',
        DagNodeKind.script => node.interactive ? 'Script' : 'Agent',
        _ => 'Agent',
      };
}
