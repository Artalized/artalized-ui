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

import '../models/hitl_input.dart';
import '../models/pack.dart';

// Drives the Pipeline Launcher screen (REQ-UI-034). Implementations send
// `pipeline.scan_inputs` (REQ-SERVER-019) to discover all input descriptors and
// `trigger_pipeline` with the unified `inputs:` map to start a run.
abstract class PipelineLauncherApiService {
  Future<List<InputDescriptor>> scanInputs(String pipelineId);

  // Lists the local git branches in the pipeline's workspace, sorted. Used to
  // populate the branch picker for `InputType.branch` inputs. Returns an empty
  // list when the workspace is not a git repo (launcher degrades to free text).
  Future<List<String>> listBranches(String pipelineId);

  // REQ-UI-064 AC-001: lists every binding profile the server reports as
  // resolvable for this pipeline (via the existing `pipeline.bindings.list`
  // command), used to populate the launcher's binding-profile selector.
  Future<List<String>> listBindingProfiles(String pipelineId);

  // Triggers a new pipeline run. [inputs] keys are `input_id` values from
  // [scanInputs]; values are the pre-supplied inputs forwarded to the engine.
  // [bindingProfile] (REQ-UI-064 AC-002), when non-null, is sent as the
  // `binding_profile` field on the trigger command, overriding the
  // pipeline's declared default for this run only.
  //
  // Returns the new run's id, taken from the `run_id` the server already
  // returns on `pipeline_triggered` -- no server contract change. The caller
  // records it in the launched-run registry (REQ-BUG-013 AC-007) so a later
  // toast can be scoped to runs this client launched, and opens a
  // run-monitor page for it (REQ-UI-102). Returns null only when the reply
  // omits `run_id` (an older server).
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  });
}

class PipelineLauncherApiException implements Exception {
  PipelineLauncherApiException(this.message, {this.missingPermissions});

  final String message;

  /// Set when the start was refused because a pack lacks permissions of the
  /// owner. No run exists then, so it can be started again once they are given.
  final MissingPackPermissions? missingPermissions;

  @override
  String toString() => 'PipelineLauncherApiException: $message';
}
