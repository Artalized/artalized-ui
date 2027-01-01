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


// REQ-BUG-013 AC-007/task-08: one launched run's id and the pipeline it was
// launched for.
class LaunchedDemoRun {
  const LaunchedDemoRun({
    required this.runId,
    required this.pipelineId,
  });

  final String runId;
  final String pipelineId;
}

// Cross-fake hop between `DemoPipelineLauncherApiService` (which mints the
// launched run id when `triggerPipeline` is called) and
// `DemoRunningPipelinesApiService` (which owns the run/node-state streams
// the Runs list, the sidebar and the status bar derive from) -- `demo_app.dart`
// builds the two fakes from separate factories, so they share no instance
// state otherwise. Mirrors the `_demoHitlResolvedRuns` relay pattern already
// used between the monitor and running-pipelines fakes in
// `demo_services.dart`. Lives in its own file (rather than in
// `demo_services.dart`, which the launcher file cannot import back without a
// circular dependency) so both sides can import it directly.
final StreamController<LaunchedDemoRun> demoLaunchedRuns =
    StreamController<LaunchedDemoRun>.broadcast();
