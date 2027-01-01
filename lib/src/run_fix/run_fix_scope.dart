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

import '../endpoints/run_action_gate.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../models/run_fix.dart';
import '../monitor/pipeline_monitor_controller.dart';
import '../theme/app_tokens.dart';
import 'run_fix_panel.dart';
import 'run_fix_sessions.dart';

/// REQ-UI-134: tells the failure banner, the failed node's card and its detail
/// panel whether the shown run may be handed to the failed-run helper, and
/// opens the hand-over. A tree without this scope offers nothing.
class RunFixScope extends InheritedNotifier<Listenable> {
  RunFixScope({
    super.key,
    required this.sessions,
    required this.controller,
    required this.project,
    required this.pipeline,
    required this.onOpenRun,
    required super.child,
  }) : super(notifier: Listenable.merge([sessions, controller]));

  final RunFixSessions sessions;
  final PipelineMonitorController controller;
  final Project project;
  final Pipeline pipeline;

  /// Opens a run in the run monitor.
  final void Function(Pipeline pipeline, String runId) onOpenRun;

  static RunFixScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RunFixScope>();

  /// Whether the shown run, or its failed node [nodeId], is offered the helper:
  /// the run ended `failed`, it is not a run of the helper itself, and the
  /// server has the helper. A node inside a called pipeline is not: the server
  /// takes a node of the run's own pipeline.
  bool offers({String? nodeId}) {
    final helper = sessions.helperOf(project.id);
    final isHelperRun =
        pipeline.id == helper?.id ||
        pipeline.pipelineConfig == runFixHelperPipelineConfig;
    return helper != null &&
        !isHelperRun &&
        controller.hasFailedRun &&
        (nodeId == null || !controller.isInSubPipeline);
  }

  bool _hasOpenSession(String? nodeId) {
    final runId = controller.selectedRun?.id;
    return runId != null && sessions.openSession(runId, nodeId: nodeId) != null;
  }

  Future<void> _open(BuildContext context, String? nodeId) async {
    final helper = sessions.helperOf(project.id);
    final run = controller.selectedRun;
    if (helper == null || run == null) return;
    final session = sessions.openOrStart(
      helper: helper,
      projectId: project.id,
      runId: run.id,
      nodeId: nodeId,
      bindingProfile: run.bindingProfile,
    );
    await showRunFixPanel(
      context,
      sessions: sessions,
      session: session,
      failedPipeline: pipeline,
      onOpenRun: onOpenRun,
    );
  }
}

/// Where a [RunFixButton] sits, which sets its size.
enum RunFixPlacement { banner, card, detail }

/// "Ask the AI helper", or nothing where the helper is not offered.
class RunFixButton extends StatelessWidget {
  /// For the whole run; the helper works out which node failed.
  const RunFixButton.forRun({super.key})
    : nodeId = null,
      placement = RunFixPlacement.banner;

  const RunFixButton.forNode(
    String this.nodeId, {
    super.key,
    required this.placement,
  });

  final String? nodeId;
  final RunFixPlacement placement;

  static const bannerKey = Key('monitor-run-fix-banner');
  static Key cardKey(String nodeId) => Key('dag-node-run-fix-$nodeId');
  static const detailKey = Key('monitor-node-run-fix');

  static const askLabel = 'Ask the AI helper';
  static const returnLabel = 'Back to the AI helper';

  Key get _buttonKey => switch (placement) {
    RunFixPlacement.banner => bannerKey,
    RunFixPlacement.card => cardKey(nodeId!),
    RunFixPlacement.detail => detailKey,
  };

  @override
  Widget build(BuildContext context) {
    final scope = RunFixScope.maybeOf(context);
    if (scope == null || !scope.offers(nodeId: nodeId)) {
      return const SizedBox.shrink();
    }
    final onCard = placement == RunFixPlacement.card;
    return Padding(
      padding: EdgeInsets.only(top: onCard ? AppSpacing.xs : AppSpacing.sm),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: withRunActionGate(
          context,
          FilledButton.tonalIcon(
            key: _buttonKey,
            onPressed: runActionsAllowed(context)
                ? () => scope._open(context, nodeId)
                : null,
            // The card's button has to fit the canvas margin under the card.
            style: onCard
                ? FilledButton.styleFrom(
                    minimumSize: const Size(0, AppSpacing.controlHeightDesktop),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                    textStyle: AppTypeScale.caption,
                  )
                : null,
            icon: Icon(Icons.auto_fix_high, size: AppIconSize.row),
            label: Text(scope._hasOpenSession(nodeId) ? returnLabel : askLabel),
          ),
        ),
      ),
    );
  }
}
