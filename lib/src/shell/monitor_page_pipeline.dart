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

import '../models/pipeline.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../running/running_pipelines_controller.dart';
import 'workbench_page.dart';

/// Resolves the [Pipeline] a `runMonitor` [page] hosts, shared by the desktop
/// page and the compact shell so both monitors see the same metadata.
///
/// The project's pipeline metadata ([PipelineOverviewController.pipelineById],
/// which carries the server's `user_invocable`) wins for a running and a
/// finished run alike. A live row's own metadata comes next, then a
/// [Pipeline.standIn], which is never user-invocable: a monitor must not
/// offer Run/Restart on the strength of a flag nothing reported.
Pipeline resolveMonitorPipeline(
  WorkbenchPage page, {
  required PipelineOverviewController overview,
  required RunningPipelinesController runningPipelines,
}) {
  final liveRow = runningPipelines.runningRuns
      .where((row) => row.runId == page.runId)
      .firstOrNull;
  final pipelineId = page.pipelineId ?? liveRow?.pipelineId;
  final known = pipelineId == null ? null : overview.pipelineById(pipelineId);
  if (known != null) return known;
  if (liveRow != null) return runningPipelines.pipelineForRow(liveRow);
  return Pipeline.standIn(id: pipelineId ?? page.runId!, status: 'unknown');
}
