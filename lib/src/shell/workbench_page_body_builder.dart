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
import 'package:provider/provider.dart';

import '../incidents/incidents_controller.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';
import '../screens/incidents_screen.dart';
import '../screens/packs_screen.dart';
import '../screens/pipeline_editor_screen.dart';
import '../screens/pipeline_monitor_screen.dart';
import '../screens/settings_screen.dart';
import '../theme/app_breakpoints.dart';
import '../theme/app_tokens.dart';
import '../threads/threads_document.dart';
import 'monitor_page_pipeline.dart';
import 'open_run_monitor.dart';
import 'project_overview_tab.dart';
import 'projects_page.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_runs_document.dart';
import 'workbench_page.dart';
import 'workbench_page_controller.dart';

/// Shows the Overview destination -- where every pipeline is browsed --
/// through the same selection `WorkbenchRail` uses.
void _openProjectOverview(BuildContext context) {
  WorkbenchDestinations.select(
    context.read<WorkbenchPageController>(),
    WorkbenchDestination.overview,
  );
}

// REQ-UI-082 AC-003: a pure mapping from [WorkbenchPage] (a run monitor or a
// pipeline editor) and, since REQ-UI-128, from [WorkbenchDestination] to the
// existing screen widget it hosts -- no screen's own body is rewritten, only
// constructed with the arguments it already takes.
class WorkbenchPageBodyBuilder {
  const WorkbenchPageBodyBuilder();

  static const desktopOnlyBodyKey = Key('workbench-desktop-only-body');
  static const desktopOnlyBackKey = Key('workbench-desktop-only-back');

  Widget build(BuildContext context, WorkbenchPage page) {
    // REQ-UI-087 AC-004: the phone layout shows a placeholder for a page it
    // cannot host. This render-time refusal lives here rather than in
    // `WorkbenchPageController`, which has no `BuildContext`.
    if (page.kind.isDesktopOnly && context.widthClass == AppWidthClass.compact) {
      return const _DesktopOnlyBody(
        key: desktopOnlyBodyKey,
        surfaceName: 'The pipeline editor',
      );
    }
    switch (page.kind) {
      case WorkbenchPageKind.runMonitor:
        return _buildRunMonitor(context, page);
      case WorkbenchPageKind.pipelineEditor:
        return buildEditor(context, page);
    }
  }

  /// REQ-UI-128 AC-001: the main-area body of a rail destination. Packs and
  /// Settings keep REQ-UI-087 AC-004's compact-width refusal.
  Widget buildDestination(
    BuildContext context,
    WorkbenchDestination destination,
  ) {
    if (destination.isDesktopOnly &&
        context.widthClass == AppWidthClass.compact) {
      return desktopOnlyPlaceholder(destination.label);
    }
    switch (destination) {
      case WorkbenchDestination.projects:
        return const ProjectsPage();
      case WorkbenchDestination.overview:
        return ProjectOverviewTab(project: context.watch<Project>());
      case WorkbenchDestination.runs:
        return const WorkbenchRunsDocument();
      case WorkbenchDestination.incidents:
        return IncidentsScreen(
          project: context.watch<Project>(),
          controller: context.watch<IncidentsController>(),
        );
      case WorkbenchDestination.packs:
        return PacksScreen(project: context.watch<Project>());
      case WorkbenchDestination.threads:
        return ThreadsDocument(
          onOpenThread: (item) =>
              openRunThread(context.read<WorkbenchPageController>(), item),
          onBrowsePipelines: () => _openProjectOverview(context),
        );
      case WorkbenchDestination.settings:
        return const SettingsScreen();
    }
  }

  /// The placeholder rendered in place of a desktop-only surface at compact
  /// width, reading "`surfaceName` is available at desktop width."
  Widget desktopOnlyPlaceholder(String surfaceName) =>
      _DesktopOnlyBody(key: desktopOnlyBodyKey, surfaceName: surfaceName);

  Widget _buildRunMonitor(BuildContext context, WorkbenchPage page) {
    final runId = page.runId;
    if (runId == null) return const _MissingEntityBody(label: 'run');
    final pipeline = _resolvePipeline(context, page);
    return PipelineMonitorScreen(
      project: context.watch<Project>(),
      pipeline: pipeline,
      initialRunId: runId,
      initialNodeId: page.nodeId,
    );
  }

  /// The editor itself, whatever the width: the shell keeps one with unsaved
  /// changes mounted behind the phone layout.
  Widget buildEditor(BuildContext context, WorkbenchPage page) {
    final pipelineId = page.pipelineId;
    if (pipelineId == null) {
      return const _MissingEntityBody(label: 'pipeline');
    }
    final overview = context.watch<PipelineOverviewController>();
    final pipeline = overview.pipelineById(pipelineId);
    if (pipeline == null) {
      // A restored page whose pipeline is gone is dropped by the shell once
      // the pipeline metadata has loaded (DEV-003); this is what shows until
      // then.
      return const _MissingEntityBody(label: 'pipeline');
    }
    // REQ-UI-082 (DEV-009): resolved once, as a plain object reference, so
    // the callbacks below never need to walk `context`'s ancestor chain --
    // `onSaveHandlerChanged`'s unregister call fires from the editor's own
    // `dispose()`, by which point the `BuildContext` this widget was built
    // with is no longer a safe place to run `context.read`/`Provider.of`
    // (the widgets library forbids ancestor lookups while a subtree is
    // being torn down).
    final pageController = context.read<WorkbenchPageController>();
    return PipelineEditorScreen(
      project: context.watch<Project>(),
      pipelineConfig: pipeline.pipelineConfig,
      pipeline: pipeline,
      overviewController: overview,
      onDirtyChanged: (dirty) => pageController.markDirty(page.id, dirty),
      onSaveHandlerChanged: (handler) {
        if (handler == null) {
          pageController.unregisterSaveHandler(page.id);
        } else {
          pageController.registerSaveHandler(page.id, handler);
        }
      },
    );
  }

  // bug-003: the project's pipeline metadata, which carries the server's
  // `user_invocable`, wins for a running and a finished run alike.
  Pipeline _resolvePipeline(BuildContext context, WorkbenchPage page) =>
      resolveMonitorPipeline(
        page,
        overview: context.watch<PipelineOverviewController>(),
        runningPipelines: context.watch<RunningPipelinesController>(),
      );
}

class _MissingEntityBody extends StatelessWidget {
  const _MissingEntityBody({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(child: Text('This $label is no longer available.'));
  }
}

/// REQ-UI-087 AC-004: rendered in place of a desktop-only page's real body
/// at compact width. Deliberately distinct from [_MissingEntityBody] --
/// "not available here" (this page exists, just not at this width) is
/// a different state from "no longer exists" (the page's entity was
/// deleted), and the two must not read the same to a test asserting either.
class _DesktopOnlyBody extends StatelessWidget {
  const _DesktopOnlyBody({super.key, required this.surfaceName});

  final String surfaceName;

  @override
  Widget build(BuildContext context) {
    final onExit = DesktopOnlyExit.maybeOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$surfaceName is available at desktop width.'),
          // REQ-UI-100 AC-008: a placeholder with no way back strands the
          // phone user; the compact shell supplies [DesktopOnlyExit].
          if (onExit != null) ...[
            const SizedBox(height: AppSpacing.md),
            FilledButton.tonal(
              key: WorkbenchPageBodyBuilder.desktopOnlyBackKey,
              onPressed: onExit,
              child: const Text('Back'),
            ),
          ],
        ],
      ),
    );
  }
}

/// REQ-UI-100 AC-008: supplied by `CompactShell` so the desktop-only
/// placeholder can offer a way back. Absent on the desktop shell, where the
/// placeholder never renders.
class DesktopOnlyExit extends InheritedWidget {
  const DesktopOnlyExit({super.key, required this.onExit, required super.child});

  final VoidCallback onExit;

  static VoidCallback? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DesktopOnlyExit>()
      ?.onExit;

  @override
  bool updateShouldNotify(DesktopOnlyExit oldWidget) =>
      onExit != oldWidget.onExit;
}
