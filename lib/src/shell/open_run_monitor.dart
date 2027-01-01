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

import '../models/pipeline.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';
import 'workbench_activity_controller.dart';
import 'workbench_page.dart';
import 'workbench_page_controller.dart';

/// REQ-UI-102 AC-5: single construction site for opening a run-monitor page.
/// Every launch surface (the launcher on a successful trigger, and the
/// pipelines table's last-run cell) calls this instead of constructing the
/// [WorkbenchPage] itself, so the runMonitor page id/kind contract has one
/// author.
void openRunMonitorPage(
  WorkbenchPageController pages, {
  required Pipeline pipeline,
  required String runId,
}) {
  pages.open(
    WorkbenchPage(
      id: WorkbenchPage.idFor(kind: WorkbenchPageKind.runMonitor, runId: runId),
      kind: WorkbenchPageKind.runMonitor,
      title: pipeline.name,
      pipelineId: pipeline.id,
      runId: runId,
    ),
  );
}

/// REQ-PIPELINE-109: opens the monitor of a run known only by its id. Its
/// pipeline comes from the runs the workbench tracks; for an older run the
/// monitor looks it up itself. Screens pushed on top of the page [context] is
/// on are left first. Null outside the workbench, where there is no page to
/// open.
ValueChanged<String>? runOpenerOf(BuildContext context) {
  final WorkbenchPageController pages;
  final PipelineOverviewController overview;
  final RunningPipelinesController runningPipelines;
  try {
    pages = context.read<WorkbenchPageController>();
    overview = context.read<PipelineOverviewController>();
    runningPipelines = context.read<RunningPipelinesController>();
  } on ProviderNotFoundException {
    return null;
  }
  final navigator = Navigator.of(context);
  final openedFrom = ModalRoute.of(context);
  return (runId) {
    if (openedFrom != null) {
      navigator.popUntil((route) => route == openedFrom);
    }
    final running = runningPipelines.runningRuns
        .where((row) => row.runId == runId)
        .firstOrNull;
    final ended = overview.recentTerminalRuns
        .where((entry) => entry.run.id == runId)
        .firstOrNull;
    pages.open(
      WorkbenchPage(
        id: WorkbenchPage.idFor(
          kind: WorkbenchPageKind.runMonitor,
          runId: runId,
        ),
        kind: WorkbenchPageKind.runMonitor,
        title: running?.pipelineName ?? ended?.pipelineName ?? runId,
        pipelineId: running?.pipelineId ?? ended?.pipelineId,
        runId: runId,
      ),
    );
  };
}

/// REQ-UI-096 AC3: opens the run-monitor page of [runId] so it
/// lands answer-focused on the waiting node [nodeId]: selected, centred,
/// inspector on Thread, reply input focused. The single entry point for
/// every Needs-you surface (sidebar, Runs page, command palette, phone card).
void openRunToAnswer(
  WorkbenchPageController pages, {
  required String runId,
  required String? pipelineId,
  required String title,
  required String nodeId,
}) {
  final pageId = WorkbenchPage.idFor(
    kind: WorkbenchPageKind.runMonitor,
    runId: runId,
  );
  pages.requestAnswer(pageId, nodeId);
  pages.open(
    WorkbenchPage(
      id: pageId,
      kind: WorkbenchPageKind.runMonitor,
      title: title,
      pipelineId: pipelineId,
      runId: runId,
      nodeId: nodeId,
    ),
  );
}

/// REQ-BUG-026: opens the run-monitor page of [item]'s run at the
/// thread's conversation: a node thread selects its node with the inspector on
/// Thread, the run-level thread opens the run's notes.
void openRunThread(WorkbenchPageController pages, WorkbenchThreadItem item) {
  final nodeId = item.thread.nodeId;
  if (!item.thread.isRunLevel && nodeId != null) {
    openRunToAnswer(
      pages,
      runId: item.runId,
      pipelineId: item.pipelineId,
      title: item.pipelineName,
      nodeId: nodeId,
    );
    return;
  }
  final pageId = WorkbenchPage.idFor(
    kind: WorkbenchPageKind.runMonitor,
    runId: item.runId,
  );
  if (item.thread.isRunLevel) pages.requestRunNotes(pageId);
  pages.open(
    WorkbenchPage(
      id: pageId,
      kind: WorkbenchPageKind.runMonitor,
      title: item.pipelineName,
      pipelineId: item.pipelineId,
      runId: item.runId,
    ),
  );
}
