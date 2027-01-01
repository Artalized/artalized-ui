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

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/pipeline_run.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';

// REQ-UI-128 AC-004: the identity a run-monitor page shows in the breadcrumbs,
// so two runs of one pipeline are told apart. Resolved at render time from the
// run's number once any live source knows it -- the openers (a just-launched
// run, a toast, a thread row) mostly do not -- and falls back to
// `runIdentityLabel`'s short run id until then.

/// The run identity label ("#6", or the short run id when no controller
/// knows the run's number) for [runId], watching the live run sources.
/// A source absent from [context] (a screen mounted outside the shell)
/// simply contributes no runs.
String resolveRunLabel(BuildContext context, String runId) {
  final knownRuns = <PipelineRun>[];
  final runningPipelines = _maybeWatch<RunningPipelinesController>(context);
  if (runningPipelines != null) {
    knownRuns
      ..addAll(runningPipelines.runningRuns.map((row) => row.run))
      ..addAll(runningPipelines.endedRuns.map((ended) => ended.run));
  }
  final overview = _maybeWatch<PipelineOverviewController>(context);
  if (overview != null) {
    knownRuns.addAll(overview.recentTerminalRuns.map((entry) => entry.run));
  }
  final runNumber = knownRuns
      .where((run) => run.id == runId)
      .map((run) => run.runNumber)
      .firstOrNull;
  return runIdentityLabel(runNumber: runNumber ?? 0, runId: runId);
}

T? _maybeWatch<T>(BuildContext context) {
  try {
    return context.watch<T>();
  } on ProviderNotFoundException {
    return null;
  }
}
