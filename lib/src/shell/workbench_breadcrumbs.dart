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

import '../models/project.dart';
import '../theme/app_tokens.dart';
import 'workbench_destination.dart';
import 'workbench_destinations.dart';
import 'workbench_page.dart';
import 'workbench_page_controller.dart';
import 'workbench_page_title.dart';

/// One rendered crumb: [label] plus, when the crumb is not the current
/// level, the action tapping it performs.
@immutable
class _Crumb {
  const _Crumb(this.label, [this.onTap]);

  final String label;
  final VoidCallback? onTap;

  bool get isCurrent => onTap == null;
}

// REQ-UI-082 AC-005 (positive half; no-back-arrow is task-09): the
// breadcrumb bar above the main area. This is the shell's header -- task-01
// built the `Scaffold` without an `AppBar` specifically because an `AppBar`
// synthesises the automatic `BackButton` the AC forbids, so this widget is
// a plain `Row` in a sized `Container`, never an `AppBar`.
//
// The crumb trail is a pure projection of the controller's location -- never
// stored separately, so it cannot drift from where the user actually is. With
// no tab strip (REQ-UI-136) it is the one location indicator, so it also carries
// the unsaved-changes marker of the editor shown.
class WorkbenchBreadcrumbs extends StatelessWidget {
  const WorkbenchBreadcrumbs({super.key});

  static const projectCrumbKey = Key('workbench-breadcrumb-project');
  static const pipelineCrumbKey = Key('workbench-breadcrumb-pipeline');
  static const runCrumbKey = Key('workbench-breadcrumb-run');
  static const surfaceCrumbKey = Key('workbench-breadcrumb-surface');

  /// Shown while the pipeline editor on screen has unsaved changes.
  static const unsavedMarkerKey = Key('workbench-breadcrumb-unsaved');

  @override
  Widget build(BuildContext context) {
    final project = context.watch<Project>();
    final pageController = context.watch<WorkbenchPageController>();
    final crumbs = _crumbsFor(context, project, pageController);

    return Container(
      height: 32,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      // REQ-UI-087 AC-001: at medium width the main area is narrower than
      // it ever was pre-breakpoints, and a long project or pipeline name
      // can exceed it -- scrolling horizontally (rather than truncating or
      // wrapping) keeps every crumb's full label reachable.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < crumbs.length; i++) ...[
              if (i > 0)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                  child: Icon(Icons.chevron_right, size: 16),
                ),
              _CrumbLabel(key: _keyFor(i, crumbs.length), crumb: crumbs[i]),
            ],
            if (pageController.hasUnsavedChanges)
              Padding(
                padding: const EdgeInsets.only(left: AppSpacing.sm),
                child: Text(
                  'Unsaved changes',
                  key: unsavedMarkerKey,
                  // REQ-UI-090 AC-004: informational, so muted, not accent.
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: context.tokens.colors.textMuted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Key _keyFor(int index, int total) {
    if (index == 0) return projectCrumbKey;
    if (index == total - 1) {
      return total == 3 ? runCrumbKey : surfaceCrumbKey;
    }
    return pipelineCrumbKey;
  }

  List<_Crumb> _crumbsFor(
    BuildContext context,
    Project project,
    WorkbenchPageController pageController,
  ) {
    final page = pageController.activePage;
    final projectCrumb = _Crumb(
      project.name,
      () => WorkbenchDestinations.select(
        pageController,
        WorkbenchDestination.overview,
      ),
    );
    if (page == null) {
      final destination = pageController.activeDestination;
      if (destination == null) return [_Crumb(project.name)];
      return [projectCrumb, _Crumb(destination.label)];
    }

    switch (page.kind) {
      case WorkbenchPageKind.runMonitor:
        final pipelineId = page.pipelineId;
        return [
          projectCrumb,
          if (pipelineId != null)
            _Crumb(
              page.title,
              () => pageController.open(
                WorkbenchPage(
                  id: WorkbenchPage.idFor(
                    kind: WorkbenchPageKind.pipelineEditor,
                    pipelineId: pipelineId,
                  ),
                  kind: WorkbenchPageKind.pipelineEditor,
                  title: page.title,
                  pipelineId: pipelineId,
                ),
              ),
            ),
          _Crumb(resolveRunLabel(context, page.runId ?? page.id)),
        ];
      case WorkbenchPageKind.pipelineEditor:
        return [projectCrumb, _Crumb(page.title)];
    }
  }
}

class _CrumbLabel extends StatelessWidget {
  const _CrumbLabel({super.key, required this.crumb});

  final _Crumb crumb;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = crumb.isCurrent
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyMedium?.copyWith(
            // REQ-UI-090 AC-004: a breadcrumb is navigational information,
            // not a selection, so it reads as muted text rather than accent.
            color: context.tokens.colors.textMuted,
          );
    if (crumb.isCurrent) {
      return Text(crumb.label, style: style);
    }
    return InkWell(
      onTap: crumb.onTap,
      child: Text(crumb.label, style: style),
    );
  }
}
