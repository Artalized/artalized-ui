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

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/project.dart';
import 'running_pipelines_controller.dart';

/// REQ-UI-122: what one project asks of the supervisor -- how many of its
/// runs are running, how many wait for human input, and how many failed
/// since the project was last active in the workbench this app session.
///
/// [running] counts live runs that are not waiting, so a run is in exactly
/// one bucket and the same run is never shown twice in a menu row.
@immutable
class ProjectAttention {
  const ProjectAttention({this.running = 0, this.waiting = 0, this.failed = 0});

  static const none = ProjectAttention();

  final int running;
  final int waiting;
  final int failed;

  /// Whether the project needs the supervisor: a run waits for input or a
  /// failure has not been seen. A running run alone does not.
  bool get needsAttention => waiting > 0 || failed > 0;

  bool get isEmpty => running == 0 && waiting == 0 && failed == 0;

  @override
  bool operator ==(Object other) =>
      other is ProjectAttention &&
      other.running == running &&
      other.waiting == waiting &&
      other.failed == failed;

  @override
  int get hashCode => Object.hash(running, waiting, failed);
}

/// REQ-UI-122: per-project attention counts for every project the workbench
/// lists, kept for the whole workbench session.
///
/// It owns a [RunningPipelinesController] of its own, subscribed to every
/// listed project, deliberately separate from the active-project controller
/// the shell rebuilds on each switch: the sidebar running list, the
/// waiting-for-you count, the Overview and Runs pages and the run toasts keep
/// reading only the active project's controller. Every count derives from run
/// state alone.
class ProjectAttentionController extends ChangeNotifier {
  ProjectAttentionController({
    required RunningPipelinesController runningPipelines,
  }) : _runningPipelines = runningPipelines {
    _runningPipelines.addListener(_onRunningChanged);
    _failureSub = _runningPipelines.runFailures.listen(_onRunFailure);
  }

  final RunningPipelinesController _runningPipelines;
  late final StreamSubscription<ProjectRunFailure> _failureSub;

  bool _disposed = false;
  String? _activeProjectId;

  // Failed run ids observed since the project was last active. A set, so a
  // repeated terminal broadcast for one run counts once.
  final Map<String, Set<String>> _unseenFailedRunIds = {};

  // The counts as of the last recompute; read by [attentionFor].
  Map<String, ProjectAttention> _attentionByProject = const {};

  /// Counts for [projectId]; [ProjectAttention.none] for an unknown project.
  ProjectAttention attentionFor(String projectId) =>
      _attentionByProject[projectId] ?? ProjectAttention.none;

  /// Whether any project other than the active one needs the supervisor.
  bool get otherProjectsNeedAttention {
    for (final entry in _attentionByProject.entries) {
      if (entry.key == _activeProjectId) continue;
      if (entry.value.needsAttention) return true;
    }
    return false;
  }

  /// Subscribes every project in [projects] (and unsubscribes removed ones).
  Future<void> setProjects(List<Project> projects) async {
    if (_disposed) return;
    final listedIds = projects.map((project) => project.id).toSet();
    _unseenFailedRunIds.removeWhere((id, _) => !listedIds.contains(id));
    await _runningPipelines.setProjects(projects);
    _recompute();
  }

  /// Marks [projectId] as the project the workbench shows. Its failures are
  /// seen from here on and the unseen count it carried is reset; a project
  /// switched away from starts counting again from this moment.
  void setActiveProject(String projectId) {
    if (_disposed) return;
    _activeProjectId = projectId;
    _unseenFailedRunIds.remove(projectId);
    _recompute();
  }

  void _onRunFailure(ProjectRunFailure failure) {
    if (_disposed || failure.projectId == _activeProjectId) return;
    _unseenFailedRunIds
        .putIfAbsent(failure.projectId, () => <String>{})
        .add(failure.runId);
    _recompute();
  }

  void _onRunningChanged() => _recompute();

  void _recompute() {
    if (_disposed) return;
    final running = <String, int>{};
    final waiting = <String, int>{};
    for (final row in _runningPipelines.runningRuns) {
      final bucket = row.hitlNeededNodes.isEmpty ? running : waiting;
      bucket[row.projectId] = (bucket[row.projectId] ?? 0) + 1;
    }
    final projectIds = <String>{
      ...running.keys,
      ...waiting.keys,
      ..._unseenFailedRunIds.keys,
    };
    final next = <String, ProjectAttention>{
      for (final projectId in projectIds)
        projectId: ProjectAttention(
          running: running[projectId] ?? 0,
          waiting: waiting[projectId] ?? 0,
          failed: _unseenFailedRunIds[projectId]?.length ?? 0,
        ),
    };
    if (mapEquals(next, _attentionByProject)) return;
    _attentionByProject = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _runningPipelines.removeListener(_onRunningChanged);
    unawaited(_failureSub.cancel());
    _runningPipelines.dispose();
    super.dispose();
  }
}

/// REQ-UI-122: hands the workbench's [ProjectAttentionController] to the
/// project switchers. An inherited notifier rather than a `provider` entry so
/// a surface mounted without a shell above it (a unit test pumping the rail
/// alone) finds none and renders without counts, instead of throwing.
class ProjectAttentionScope
    extends InheritedNotifier<ProjectAttentionController> {
  const ProjectAttentionScope({
    super.key,
    required ProjectAttentionController controller,
    required super.child,
  }) : super(notifier: controller);

  /// The controller above [context], watched; null when there is none.
  static ProjectAttentionController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ProjectAttentionScope>()
      ?.notifier;

  /// The controller above [context] without subscribing to its changes.
  static ProjectAttentionController? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ProjectAttentionScope>()?.notifier;
}
