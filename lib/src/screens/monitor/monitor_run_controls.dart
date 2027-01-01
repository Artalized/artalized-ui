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

import '../../endpoints/run_action_gate.dart';
import 'package:flutter/material.dart';

import '../../models/pipeline.dart';
import '../../models/project.dart';
import '../../monitor/pipeline_monitor_controller.dart';
import '../../tooltips/app_tooltips.dart';
import '../pipeline_launcher_screen.dart';
import '../../theme/app_breakpoints.dart';
import '../../theme/app_tokens.dart';

// REQ-UI-083 task-08 (AC-005): the run header's labelled Run/Restart,
// Pause/Resume and Stop controls -- replaces `_PipelineControls`' four
// icon-only stubs (kept, pre-task, directly in `pipeline_monitor_screen.dart`'s
// AppBar; three of its four buttons were permanently disabled). Rendered into
// `MonitorRunHeader.controlsSlot`, the seam task-05 left for this task.
//
// REQ-SERVER-037 wires the run-level `runs.pause`/`runs.resume` verbs: the
// button in this position toggles between Pause (on a `running` run) and
// Resume (on a `paused` one), driven by `PipelineMonitorController.
// canPauseRun`/`canResumeRun`.
//
// **Run and Restart are the same action wearing two labels, not two
// controls.** Both are enabled by the exact same predicate
// (`!hasActiveRun` -- see `PipelineMonitorController.canRestartRun`'s own doc
// comment) and both open the identical `PipelineLauncherScreen` dialog, so
// presenting them as separate buttons would show two controls that are
// always simultaneously enabled or disabled and always do the same thing.
// This renders ONE button whose label and key follow whether any run has
// been triggered yet (see DEV recorded for this task): `runKey`/"Run" before
// the first run, `restartKey`/"Restart" once a run exists to restart.
//
// REQ-UI-100 AC-003/AC-004: only the actions valid for the selected run's
// state render (running -> Pause + Stop, paused -> Resume + Stop, no active
// run -> Run/Restart), never permanently disabled ones. At compact width
// Stop stays an inline labelled button and every other action -- plus the
// header's secondary [overflowActions] -- moves into one overflow menu.
//
// A pipeline that is not user-invocable (a helper such as the editor fix
// helper) is started by the feature that owns it, with that feature's inputs.
// The launcher would start it with none of them, so its monitor offers no
// Run/Restart (see [canLaunch]) and shows a hint naming where it starts.
class MonitorRunControls extends StatelessWidget {
  const MonitorRunControls({
    super.key,
    required this.controller,
    required this.project,
    required this.pipeline,
    this.overflowActions = const [],
  });

  final PipelineMonitorController controller;
  final Project project;
  final Pipeline pipeline;

  /// Secondary header actions (Open in editor, Run test cases, renderer
  /// toggle) listed in the compact overflow menu after the run controls.
  final List<MonitorOverflowAction> overflowActions;

  static const overflowMenuKey = Key('monitor-run-control-overflow');

  /// Key of the overflow menu item for [action] (a run-control name such as
  /// `pause`, or a [MonitorOverflowAction.id]).
  static Key overflowItemKey(String action) =>
      Key('monitor-run-control-overflow-$action');

  static const runKey = Key('monitor-run-control-run');
  static const pauseKey = Key('monitor-run-control-pause');
  static const resumeKey = Key('monitor-run-control-resume');
  static const stopKey = Key('monitor-run-control-stop');
  static const restartKey = Key('monitor-run-control-restart');
  static const notInvocableHintKey = Key('monitor-run-control-not-invocable');

  /// Whether the monitor may open the launcher for [pipeline]: no run of it
  /// is active and the pipeline is user-invocable. Shared by the Run/Restart
  /// button and the F5 shortcut.
  static bool canLaunch(
    PipelineMonitorController controller,
    Pipeline pipeline,
  ) => controller.canRestartRun && pipeline.userInvocable;

  void _openLauncher(BuildContext context) =>
      openLauncher(context, project: project, pipeline: pipeline);

  // REQ-UI-085 AC-003: exposed so the shared shortcut registry (F5, wired
  // in `PipelineMonitorScreen`) opens the exact same dialog the Run/Restart
  // button does, rather than a second parallel code path.
  static void openLauncher(
    BuildContext context, {
    required Project project,
    required Pipeline pipeline,
  }) {
    showDialog<void>(
      context: context,
      builder: (_) => Dialog.fullscreen(
        child: PipelineLauncherScreen(project: project, pipeline: pipeline),
      ),
    );
  }

  Future<void> _confirmAndStop(BuildContext context) =>
      confirmAndStop(context, controller);

  // REQ-UI-085 AC-003: exposed so Shift+F5 drives the same confirm-then-
  // cancel flow as the Stop button.
  static Future<void> confirmAndStop(
    BuildContext context,
    PipelineMonitorController controller,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop this run?'),
        content: const Text(
          'The run will be cancelled and cannot be resumed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.cancelSelectedRun();
    }
  }

  @override
  Widget build(BuildContext context) {
    final actions = _validActions(context);
    final errorIcon = _errorIcon(context);
    final notInvocableHint = _notInvocableHint();
    if (context.isCompact) {
      return _buildCompact(context, actions, errorIcon, notInvocableHint);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in actions)
          _LabelledControlButton(
            key: action.key,
            icon: action.icon,
            label: action.label,
            enabled: action.enabled,
            tooltip: action.tooltip,
            onPressed: action.onPressed,
          ),
        ?notInvocableHint,
        ?errorIcon,
      ],
    );
  }

  Widget _buildCompact(
    BuildContext context,
    List<_ControlAction> actions,
    Widget? errorIcon,
    Widget? notInvocableHint,
  ) {
    final stop = actions.where((action) => action.name == 'stop').firstOrNull;
    final menuControls = actions.where((action) => action.name != 'stop');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stop != null)
          _LabelledControlButton(
            key: stop.key,
            icon: stop.icon,
            label: stop.label,
            enabled: stop.enabled,
            tooltip: stop.tooltip,
            onPressed: stop.onPressed,
          ),
        ?notInvocableHint,
        ?errorIcon,
        PopupMenuButton<VoidCallback>(
          key: overflowMenuKey,
          tooltip: 'More actions',
          icon: const Icon(Icons.more_vert),
          onSelected: (callback) => callback(),
          itemBuilder: (_) => [
            for (final action in menuControls)
              PopupMenuItem<VoidCallback>(
                key: overflowItemKey(action.name),
                value: action.onPressed,
                enabled: action.enabled,
                child: _OverflowItemLabel(
                  icon: action.icon,
                  label: action.label,
                ),
              ),
            for (final extra in overflowActions)
              PopupMenuItem<VoidCallback>(
                key: overflowItemKey(extra.id),
                value: extra.onPressed,
                child: _OverflowItemLabel(icon: extra.icon, label: extra.label),
              ),
          ],
        ),
      ],
    );
  }

  // REQ-UI-100 AC-003: the actions valid for the selected run's state.
  List<_ControlAction> _validActions(BuildContext context) {
    final actions = _stateValidActions(context);
    final blocked = runActionsBlockedMessage(context);
    if (blocked == null) return actions;
    return [
      for (final action in actions)
        _ControlAction(
          name: action.name,
          key: action.key,
          icon: action.icon,
          label: action.label,
          enabled: false,
          tooltip: blocked,
          onPressed: action.onPressed,
        ),
    ];
  }

  List<_ControlAction> _stateValidActions(BuildContext context) {
    // A run has been triggered at least once for this pipeline once any run
    // is indexed -- that is the only signal available here (there is no
    // dedicated "has this pipeline ever run" flag), and it is exactly the
    // condition that should flip the merged button from "Run" to "Restart".
    final hasRunHistory = controller.runs.isNotEmpty;
    if (!controller.hasActiveRun) {
      if (!pipeline.userInvocable) return const [];
      return [
        _ControlAction(
          name: hasRunHistory ? 'restart' : 'run',
          key: hasRunHistory ? restartKey : runKey,
          icon: hasRunHistory ? Icons.replay : Icons.play_arrow,
          label: hasRunHistory ? 'Restart' : 'Run',
          enabled: controller.canRestartRun,
          tooltip: AppTooltips.monitor.controlRun,
          onPressed: () => _openLauncher(context),
        ),
      ];
    }
    final isPaused = controller.selectedRun?.status == 'paused';
    return [
      if (isPaused)
        _ControlAction(
          name: 'resume',
          key: resumeKey,
          icon: Icons.play_arrow,
          label: 'Resume',
          enabled: controller.canResumeRun,
          tooltip: AppTooltips.monitor.controlResume,
          onPressed: () => controller.resumeSelectedRun(),
        )
      else
        _ControlAction(
          name: 'pause',
          key: pauseKey,
          icon: Icons.pause,
          label: 'Pause',
          enabled: controller.canPauseRun,
          tooltip: AppTooltips.monitor.controlPause,
          onPressed: () => controller.pauseSelectedRun(),
        ),
      _ControlAction(
        name: 'stop',
        key: stopKey,
        icon: Icons.stop,
        label: 'Stop',
        enabled: controller.canStopRun,
        tooltip: AppTooltips.monitor.controlStop,
        onPressed: () => _confirmAndStop(context),
      ),
    ];
  }

  // Shown in place of Run/Restart when no run is active, so the missing
  // action is explained rather than silently absent.
  Widget? _notInvocableHint() {
    if (pipeline.userInvocable || controller.hasActiveRun) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: Tooltip(
        message: AppTooltips.monitor.controlRunNotInvocable,
        child: const Icon(
          Icons.info_outline,
          key: notInvocableHintKey,
          size: 18,
        ),
      ),
    );
  }

  Widget? _errorIcon(BuildContext context) {
    final error = controller.runControlError;
    if (error == null) return null;
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      child: Tooltip(
        message: error,
        child: Icon(
          Icons.error_outline,
          size: 18,
          color: Theme.of(context).colorScheme.error,
        ),
      ),
    );
  }
}

/// A secondary monitor-header action exposed as data so the compact
/// overflow menu can list it (REQ-UI-100 AC-004).
class MonitorOverflowAction {
  const MonitorOverflowAction({
    required this.id,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String id;
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
}

class _ControlAction {
  const _ControlAction({
    required this.name,
    required this.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    this.tooltip,
  });

  final String name;
  final Key key;
  final IconData icon;
  final String label;
  final bool enabled;
  final String? tooltip;
  final VoidCallback onPressed;
}

class _OverflowItemLabel extends StatelessWidget {
  const _OverflowItemLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: AppSpacing.sm),
        Text(label),
      ],
    );
  }
}

// A single labelled control button (AC-005 requires a visible label, not
// only an icon behind a hover tooltip).
class _LabelledControlButton extends StatelessWidget {
  const _LabelledControlButton({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final effectiveColor =
        enabled ? colorScheme.onSurface : colorScheme.onSurface.withValues(alpha: 0.38);

    final button = TextButton.icon(
      icon: Icon(icon, size: 18, color: effectiveColor),
      label: Text(label, style: TextStyle(color: effectiveColor)),
      onPressed: enabled ? onPressed : null,
    );

    if (tooltip == null) {
      return button;
    }
    return Tooltip(message: tooltip!, child: button);
  }
}
