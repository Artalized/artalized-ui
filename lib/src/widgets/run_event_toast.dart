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

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

// REQ-UI-089 AC-002, re-scoped by REQ-BUG-013 AC-007: finished/failed/
// waiting-for-you toasts, bottom-right, linking to the run, auto-dismissing.
// This file is presentation-only -- it has no dependency on
// `RunningPipelinesController` or the shell -- so it runs in parallel with
// the other primitives; task 09 imports it and supplies the notifications
// from the controller's existing run/node broadcasts.
//
// `started` was dropped from the surfaced kinds (REQ-BUG-013 AC-007): a
// toast per run start, including every run someone else launched, was noise
// the resolved policy no longer wants.
//
// `ScaffoldMessenger`/`SnackBar` is deliberately not used: the AC needs
// bottom-**right** placement, a link into the run, and multiple concurrent
// toasts, while `SnackBar` is bottom-centre/full-width and single-at-a-time.

/// The run events this requirement surfaces as a toast.
enum RunEventKind { finished, failed, waitingForYou }

/// One immutable toast notification.
@immutable
class RunEventNotification {
  const RunEventNotification({
    required this.id,
    required this.kind,
    required this.runId,
    required this.pipelineId,
    required this.pipelineName,
    required this.runLabel,
  });

  /// Unique per toast (not per run -- a run can raise more than one event).
  final String id;
  final RunEventKind kind;
  final String runId;
  final String pipelineId;
  final String pipelineName;
  /// The run's identity as run lists show it ([runIdentityLabel]): `#N`,
  /// or an id fragment only when the run number is unknown.
  final String runLabel;
}

String _headlineFor(RunEventKind kind) => switch (kind) {
      RunEventKind.finished => 'Run finished',
      RunEventKind.failed => 'Run failed',
      RunEventKind.waitingForYou => 'Waiting for you',
    };

IconData _iconFor(RunEventKind kind) => switch (kind) {
      RunEventKind.finished => Icons.check_circle,
      RunEventKind.failed => Icons.cancel,
      RunEventKind.waitingForYou => Icons.front_hand,
    };

Color _colorFor(RunEventKind kind, BuildContext context) {
  final status = context.tokens.status;
  return switch (kind) {
    RunEventKind.finished => status.succeeded,
    RunEventKind.failed => status.failed,
    RunEventKind.waitingForYou => status.waitingForHuman,
  };
}

/// One toast card: kind icon + colour, a headline, the pipeline name and
/// short run id as the body, a tap target linking to the run, and a close
/// button.
class RunEventToast extends StatelessWidget {
  const RunEventToast({
    super.key,
    required this.notification,
    required this.onOpenRun,
    required this.onDismiss,
  });

  static Key toastKeyFor(String runId) => Key('run-event-toast-$runId');
  static const Key openKey = Key('run-event-toast-open');
  static const Key dismissKey = Key('run-event-toast-dismiss');

  final RunEventNotification notification;
  final ValueChanged<String> onOpenRun;
  final ValueChanged<String> onDismiss;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final iconColor = _colorFor(notification.kind, context);

    return Material(
      key: toastKeyFor(notification.runId),
      color: tokens.colors.raised,
      elevation: AppElevation.overlay,
      borderRadius: AppRadius.cardRadius,
      child: InkWell(
        key: RunEventToast.openKey,
        borderRadius: AppRadius.cardRadius,
        onTap: () => onOpenRun(notification.runId),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_iconFor(notification.kind), color: iconColor),
              const SizedBox(width: AppSpacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _headlineFor(notification.kind),
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(color: tokens.colors.text),
                    ),
                    Text(
                      '${notification.pipelineName} · ${notification.runLabel}',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: tokens.colors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              IconButton(
                key: RunEventToast.dismissKey,
                icon: Icon(Icons.close, color: tokens.colors.textFaint),
                iconSize: 16,
                onPressed: () => onDismiss(notification.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders up to 3 [RunEventNotification]s stacked bottom-right, newest at
/// the bottom, dropping the oldest beyond the cap so a burst of run events
/// cannot cover the app. Owns one [Timer] per notification id, auto-firing
/// [onDismissed] after [autoDismissAfter] (default 6s) -- pass
/// `Duration.zero`, or a test-friendly short duration, to make the timing
/// testable.
class RunEventToastHost extends StatefulWidget {
  const RunEventToastHost({
    super.key,
    required this.notifications,
    required this.onOpenRun,
    required this.onDismissed,
    this.autoDismissAfter = const Duration(seconds: 6),
    this.maxVisible = 3,
  });

  final List<RunEventNotification> notifications;
  final ValueChanged<String> onOpenRun;
  final ValueChanged<String> onDismissed;
  final Duration autoDismissAfter;
  final int maxVisible;

  @override
  State<RunEventToastHost> createState() => _RunEventToastHostState();
}

class _RunEventToastHostState extends State<RunEventToastHost> {
  final Map<String, Timer> _timers = {};

  @override
  void initState() {
    super.initState();
    _scheduleTimers();
  }

  @override
  void didUpdateWidget(RunEventToastHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleTimers();
  }

  void _scheduleTimers() {
    final liveIds = widget.notifications.map((n) => n.id).toSet();

    // Cancel timers for notifications that are gone (dismissed elsewhere).
    _timers.removeWhere((id, timer) {
      if (liveIds.contains(id)) {
        return false;
      }
      timer.cancel();
      return true;
    });

    for (final notification in widget.notifications) {
      if (_timers.containsKey(notification.id)) {
        continue;
      }
      _timers[notification.id] = Timer(widget.autoDismissAfter, () {
        _timers.remove(notification.id);
        widget.onDismissed(notification.id);
      });
    }
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.notifications.length > widget.maxVisible
        ? widget.notifications.sublist(
            widget.notifications.length - widget.maxVisible)
        : widget.notifications;

    // REQ-UI-097 AC-009: no slide or fade while the platform has animations
    // turned off -- a toast simply appears.
    final animationDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 150);

    return Positioned(
      right: AppSpacing.lg,
      bottom: AppSpacing.lg,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final notification in visible)
              Padding(
                key: ValueKey(notification.id),
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: animationDuration,
                  builder: (context, value, child) => AnimatedSlide(
                    duration: animationDuration,
                    offset: Offset(0, 1 - value),
                    child: AnimatedOpacity(
                      duration: animationDuration,
                      opacity: value,
                      child: child,
                    ),
                  ),
                  child: RunEventToast(
                    notification: notification,
                    onOpenRun: widget.onOpenRun,
                    onDismiss: widget.onDismissed,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
