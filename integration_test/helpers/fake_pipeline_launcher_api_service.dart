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

import 'package:artalized_ui/artalized_ui.dart';

class FakePipelineLauncherApiService implements PipelineLauncherApiService {
  FakePipelineLauncherApiService({
    List<InputDescriptor>? scan,
    List<String>? branches,
    List<String>? bindingProfiles,
    this.scanShouldFail = false,
    this.triggerShouldFail = false,
    this.nextRunId = 'run-fake-1',
    this.missingPermissions,
  })  : _scan = scan ?? const [],
        _branches = branches ?? const [],
        _bindingProfiles = bindingProfiles ?? const [];

  final List<InputDescriptor> _scan;
  final List<String> _branches;
  final List<String> _bindingProfiles;
  final bool scanShouldFail;
  final bool triggerShouldFail;
  // Configurable run id returned by triggerPipeline; null models a server
  // reply that omits `run_id`.
  final String? nextRunId;

  /// Asked at every start: what a pack still lacks, which refuses the start.
  final MissingPackPermissions? Function()? missingPermissions;

  // Records every triggerPipeline call so tests can assert on the inputs map.
  final List<TriggerCall> triggerCalls = [];
  int listBranchesCalls = 0;
  int listBindingProfilesCalls = 0;

  @override
  Future<List<InputDescriptor>> scanInputs(String pipelineId) async {
    if (scanShouldFail) {
      throw PipelineLauncherApiException('injected scan failure');
    }
    return _scan;
  }

  @override
  Future<List<String>> listBranches(String pipelineId) async {
    listBranchesCalls++;
    return _branches;
  }

  @override
  Future<List<String>> listBindingProfiles(String pipelineId) async {
    listBindingProfilesCalls++;
    return _bindingProfiles;
  }

  @override
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  }) async {
    triggerCalls.add(TriggerCall(
      pipelineId: pipelineId,
      inputs: inputs,
      bindingProfile: bindingProfile,
    ));
    if (triggerShouldFail) {
      throw PipelineLauncherApiException('injected trigger failure');
    }
    final missing = missingPermissions?.call();
    if (missing != null) {
      throw PipelineLauncherApiException(
        "the pack '${missing.pack}' cannot be used yet",
        missingPermissions: missing,
      );
    }
    return nextRunId;
  }
}

class TriggerCall {
  TriggerCall({
    required this.pipelineId,
    required this.inputs,
    this.bindingProfile,
  });

  final String pipelineId;
  final Map<String, String> inputs;
  final String? bindingProfile;
}
