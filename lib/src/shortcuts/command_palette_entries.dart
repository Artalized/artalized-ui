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

import '../connection/connection_controller.dart';
import '../connection/connection_failure_simulator.dart';
import '../copy/status_labels.dart';
import '../incidents/incident_group.dart';
import '../incidents/incidents_controller.dart';
import '../models/project.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';
import '../models/pipeline_run.dart';
import '../shell/open_run_monitor.dart';
import '../shell/workbench_destination.dart';
import '../shell/workbench_destinations.dart';
import '../shell/workbench_page.dart';
import '../shell/workbench_page_controller.dart';
import '../theme/theme_mode_controller.dart';
import 'fuzzy_match.dart';

/// One row the command palette can show and execute (REQ-UI-085 AC-001,
/// AC-002). [category] groups entries in the unfiltered (empty-query) list
/// and labels each row's leading chip; [subtitle] is the secondary line
/// (status/id detail); [icon] mirrors the equivalent mouse-path affordance
/// (the workbench rail icon, the overview tile's run icon, etc.) so a
/// palette row reads as "the same thing" as its click-path counterpart.
@immutable
class PaletteEntry {
  const PaletteEntry({
    required this.id,
    required this.title,
    required this.category,
    required this.icon,
    required this.execute,
    this.subtitle,
  });

  final String id;
  final String title;
  final String? subtitle;
  final String category;
  final IconData icon;

  /// The effect of choosing this row: a controller call or a page-controller
  /// `open`. Every palette action runs without a live [BuildContext];
  /// launching a pipeline opens the docked launch panel through the page
  /// controller rather than a dialog.
  final VoidCallback execute;
}

/// Builds the full, unfiltered set of [PaletteEntry] rows from exactly the
/// controllers the workbench shell already holds (REQ-UI-085 recorded
/// refinement default) -- no new fetch, no new server message. Every
/// argument is read once, at palette-open time, from
/// `WorkbenchShortcutsHost`'s own descendant context (see that file's doc
/// comment for why the palette cannot look these up itself via `Provider`
/// once shown through `showDialog`).
List<PaletteEntry> buildPaletteEntries({
  required List<Project> projects,
  required WorkbenchPageController pageController,
  required PipelineOverviewController overview,
  required RunningPipelinesController runningPipelines,
  required IncidentsController incidents,
  required ThemeModeController themeMode,
  required ConnectionController connectionController,
  ConnectionFailureSimulator? connectionFailureSimulator,
}) {
  final entries = <PaletteEntry>[];

  // REQ-UI-135: the Projects entries open the Projects page; the per-project
  // ones land on that project there. Switching is the sidebar switcher's job.
  void openProjectsPage() => WorkbenchDestinations.select(
    pageController,
    WorkbenchDestination.projects,
  );
  entries.add(
    PaletteEntry(
      id: 'projects:manage',
      title: 'Manage projects',
      subtitle: 'Open the Projects page',
      category: 'Projects',
      icon: Icons.folder_outlined,
      execute: openProjectsPage,
    ),
  );
  for (final project in projects) {
    entries.add(
      PaletteEntry(
        id: 'project:${project.id}',
        title: project.name,
        subtitle: 'Show on the Projects page',
        category: 'Projects',
        icon: Icons.folder_outlined,
        execute: () {
          pageController.requestProjectFocus(project.id);
          openProjectsPage();
        },
      ),
    );
  }

  // AC-002 "open pipeline in editor" / AC-001 pipeline entities.
  for (final pipeline in overview.allPipelines) {
    entries.add(
      PaletteEntry(
        id: 'pipeline:${pipeline.id}',
        title: pipeline.name,
        subtitle: 'Open in editor',
        category: 'Pipelines',
        icon: Icons.dashboard_outlined,
        execute: () => pageController.open(
          WorkbenchPage(
            id: WorkbenchPage.idFor(
              kind: WorkbenchPageKind.pipelineEditor,
              pipelineId: pipeline.id,
            ),
            kind: WorkbenchPageKind.pipelineEditor,
            title: pipeline.name,
            pipelineId: pipeline.id,
          ),
        ),
      ),
    );
    // AC-002 "launch pipeline" -- a second, distinct entry per invocable
    // pipeline, the same effect as the overview tile's own Run button
    // (`_openLauncher` in monitor_run_controls.dart / the overview tile).
    if (pipeline.userInvocable) {
      entries.add(
        PaletteEntry(
          id: 'launch:${pipeline.id}',
          title: 'Launch ${pipeline.name}',
          subtitle: 'Open the launch panel for this pipeline',
          category: 'Pipelines',
          icon: Icons.play_arrow,
          execute: () {
            pageController.requestLaunch(pipeline.id);
            WorkbenchDestinations.select(
              pageController,
              WorkbenchDestination.overview,
            );
          },
        ),
      );
    }
  }

  // REQ-UI-096 AC3: one entry per node waiting for the user, landing
  // answer-focused on it -- the palette's Needs-you list.
  for (final row in runningPipelines.runningRuns) {
    for (final node in row.hitlNeededNodes) {
      entries.add(
        PaletteEntry(
          id: 'needs-you:${row.runId}:${node.shortId}',
          title: 'Answer ${node.name}',
          subtitle:
              '${row.pipelineName} · ${runIdentityLabel(runNumber: row.run.runNumber, runId: row.runId)}',
          category: 'Needs you',
          icon: Icons.pan_tool_outlined,
          execute: () => openRunToAnswer(
            pageController,
            runId: row.runId,
            pipelineId: row.pipelineId,
            title: row.pipelineName,
            nodeId: node.shortId,
          ),
        ),
      );
    }
  }

  // AC-002 "jump to run" / AC-001 run entities.
  for (final row in runningPipelines.runningRuns) {
    entries.add(
      PaletteEntry(
        id: 'run:${row.runId}',
        // REQ-UI-097 AC3: two runs of one pipeline stay distinguishable by
        // run number (`#N`, `runIdentityLabel`) and status.
        title:
            '${row.pipelineName} ${runIdentityLabel(runNumber: row.run.runNumber, runId: row.runId)}',
        subtitle: runStatusLabel(row.displayStatus),
        category: 'Runs',
        icon: Icons.play_circle_outline,
        execute: () => pageController.open(
          WorkbenchPage(
            id: WorkbenchPage.idFor(
              kind: WorkbenchPageKind.runMonitor,
              runId: row.runId,
            ),
            kind: WorkbenchPageKind.runMonitor,
            title: row.pipelineName,
            pipelineId: row.pipelineId,
            runId: row.runId,
          ),
        ),
      ),
    );
  }

  // AC-001 incident entities -- jumps straight to the failing node, same
  // as `IncidentsScreen`'s own row tap.
  for (final IncidentGroup(newest: incident) in incidents.groups) {
    if (incident.resolved) continue;
    final pipelineName = incidents.pipelineName(incident.openPipelineId);
    entries.add(
      PaletteEntry(
        id: 'incident:${incident.id}',
        title: incident.failureReason,
        subtitle: pipelineName,
        category: 'Incidents',
        icon: Icons.report_gmailerrorred_outlined,
        execute: () => pageController.open(
          WorkbenchPage(
            id: WorkbenchPage.idFor(
              kind: WorkbenchPageKind.runMonitor,
              runId: incident.rootRunId,
            ),
            kind: WorkbenchPageKind.runMonitor,
            title: pipelineName,
            pipelineId: incident.openPipelineId,
            runId: incident.rootRunId,
            nodeId: incident.openNodeId,
          ),
        ),
      ),
    );
  }

  // AC-002's three remaining fixed actions -- each a singleton, no target
  // entity to enumerate.
  entries.add(
    PaletteEntry(
      id: 'action:openIncidents',
      title: 'Open incidents',
      category: 'Actions',
      icon: Icons.report_gmailerrorred_outlined,
      execute: () => WorkbenchDestinations.select(
        pageController,
        WorkbenchDestination.incidents,
      ),
    ),
  );
  entries.add(
    PaletteEntry(
      id: 'action:toggleTheme',
      title: 'Toggle theme',
      category: 'Actions',
      icon: Icons.brightness_6_outlined,
      execute: () => unawaited(_toggleTheme(themeMode)),
    ),
  );
  entries.add(
    PaletteEntry(
      id: 'action:openSettings',
      title: 'Open settings',
      category: 'Actions',
      icon: Icons.settings_outlined,
      execute: () => WorkbenchDestinations.select(
        pageController,
        WorkbenchDestination.settings,
      ),
    ),
  );

  // Demo-only (REQ-UI-095 demo step 4): only present when the offline demo
  // build supplies a simulator (`demo_app.dart`); absent in the real,
  // server-backed app.
  if (connectionFailureSimulator != null) {
    entries.add(
      PaletteEntry(
        id: 'action:simulateConnectionFailure',
        title: connectionFailureSimulator.isSimulatingFailure
            ? 'Simulate connection restored'
            : 'Simulate connection lost',
        category: 'Actions',
        icon: Icons.wifi_off_outlined,
        execute: () => unawaited(
          _toggleConnectionFailure(
            connectionFailureSimulator,
            connectionController,
          ),
        ),
      ),
    );
  }

  return entries;
}

Future<void> _toggleTheme(ThemeModeController themeMode) {
  final next = switch (themeMode.mode) {
    ThemeMode.light => ThemeMode.dark,
    ThemeMode.dark => ThemeMode.system,
    ThemeMode.system => ThemeMode.light,
  };
  return themeMode.setMode(next);
}

// Flips the demo's simulated failure and forces an immediate recheck (rather
// than waiting out ConnectionController's poll interval), so the palette
// action's effect on the connection-status banner is immediately visible.
Future<void> _toggleConnectionFailure(
  ConnectionFailureSimulator simulator,
  ConnectionController connectionController,
) {
  simulator.toggle();
  return connectionController.checkNow();
}

/// The maximum number of rows [filterPaletteEntries] returns, so a workspace
/// with hundreds of runs cannot make the palette's result list unbounded
/// (REQ-UI-085 task-03, an authored guard rather than a requirement clause).
const int paletteEntryCap = 50;

/// [PaletteEntry.category] values in the tie-break order task-03 specifies:
/// Needs you (REQ-UI-096) first, then actions, projects, pipelines, runs,
/// incidents. A category not
/// in this list (there is none today) sorts after all of these.
const List<String> _paletteCategoryOrder = <String>[
  // REQ-UI-096: a waiting agent is the most urgent thing the palette lists.
  'Needs you',
  'Actions',
  'Projects',
  'Pipelines',
  'Runs',
  'Incidents',
];

int _categoryRank(String category) {
  final index = _paletteCategoryOrder.indexOf(category);
  return index == -1 ? _paletteCategoryOrder.length : index;
}

/// Fuzzy-filters [entries] against [query] (an empty query matches every
/// entry, all scored equally), sorted by descending match score, then by
/// [PaletteEntry.category] in [_paletteCategoryOrder], then by title -- and
/// capped at [paletteEntryCap] entries.
///
/// A [PaletteEntry] whose title alone does not match falls back to scoring
/// `'${title} ${subtitle}'`, so e.g. a run entry is still reachable by its
/// pipeline name even though the run's own title is its id.
List<PaletteEntry> filterPaletteEntries(
  List<PaletteEntry> entries,
  String query,
) {
  final scored = <(PaletteEntry, int)>[];
  for (final entry in entries) {
    final match =
        fuzzyMatch(query, entry.title) ??
        fuzzyMatch(query, '${entry.title} ${entry.subtitle ?? ''}');
    if (match != null) scored.add((entry, match.score));
  }
  scored.sort((a, b) {
    final scoreComparison = b.$2.compareTo(a.$2);
    if (scoreComparison != 0) return scoreComparison;
    final categoryComparison = _categoryRank(
      a.$1.category,
    ).compareTo(_categoryRank(b.$1.category));
    if (categoryComparison != 0) return categoryComparison;
    return a.$1.title.compareTo(b.$1.title);
  });
  return scored.map((pair) => pair.$1).take(paletteEntryCap).toList();
}
