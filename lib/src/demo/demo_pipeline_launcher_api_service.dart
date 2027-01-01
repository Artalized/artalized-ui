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
import '../pipelines/pipeline_launcher_api_service.dart';
import 'demo_launch_relay.dart';
import 'demo_services.dart';

// REQ-BUG-013 AC-007/task-08: a session-unique counter backing every
// launched run id -- module-level (not per-instance) so two
// `DemoPipelineLauncherApiService` instances in the same session (the demo
// build only ever constructs one, but a test may construct several) can
// never mint the same id.
int _demoLaunchedRunSeq = 0;

// Demo-mode launcher: serves representative descriptors covering all input
// types and one dynamic descriptor so the unified launcher form (REQ-UI-034)
// is fully exercisable in the demo build without a live server (AC-008).
//
// REQ-UI-063: a pipeline's declared `context:` field (e.g. `branch: relevant`)
// surfaces through the SAME `pipeline.scan_inputs` response and the SAME
// [InputDescriptor] shape as any other declared input -- the wire-level
// `source` discriminator ("external" vs "hitl" vs "context") is server-side
// bookkeeping only; [InputDescriptor] itself never parses or branches on it
// (see `ui/lib/src/models/hitl_input.dart`). `source_branch` below therefore
// already demonstrates, byte-for-byte, how a context-declared branch field
// renders in this demo build; no separate fake descriptor is needed for it.
class DemoPipelineLauncherApiService implements PipelineLauncherApiService {
  static const _topicChoices = ['frontend', 'backend', 'documentation'];
  static const _modeChoices = ['default', '2-pass'];

  // REQ-UI-086 AC-005: keyed per pipeline id rather than returning the same
  // descriptors for every pipeline. `demo-agent-dialogue` (the offline demo's
  // stand-in for `demo/pipelines/agent-dialogue.yaml`, which declares no
  // pipeline-level `inputs:` of its own) returns a representative set
  // exercising every input type, including the required-choice/no-default
  // case the removed skip sentinel used to hide. Every other pipeline
  // returns no descriptors, keeping REQ-UI-064 bug-001's selector-only
  // launcher rendering exercisable offline.
  @override
  Future<List<InputDescriptor>> scanInputs(String pipelineId) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (pipelineId != 'demo-agent-dialogue') return const [];
    return const [
      InputDescriptor(
        inputId: 'topic',
        label: 'Topic',
        type: InputType.choice,
        choices: _topicChoices,
        isRequired: true,
      ),
      // A choice input that declares a default: the launcher preselects
      // 'default' and omits the redundant '— skip —' sentinel (bug-003).
      InputDescriptor(
        inputId: 'mode',
        label: 'Optimization mode',
        type: InputType.choice,
        choices: _modeChoices,
        defaultValue: 'default',
      ),
      InputDescriptor(
        inputId: 'notes',
        label: 'Additional notes',
        type: InputType.text,
      ),
      InputDescriptor(
        inputId: 'max_iterations',
        label: 'Max iterations',
        type: InputType.number,
        min: 1,
        max: 100,
      ),
      InputDescriptor(
        inputId: 'dry_run',
        label: 'Dry run',
        type: InputType.boolean,
      ),
      // Renders identically to a context-declared `branch` field (REQ-UI-063)
      // -- see the class-level note above.
      InputDescriptor(
        inputId: 'source_branch',
        label: 'Source branch',
        type: InputType.branch,
        isRequired: true,
      ),
      InputDescriptor(
        inputId: 'review_node',
        label: 'Review',
        type: InputType.text,
        isDynamic: true,
      ),
    ];
  }

  @override
  Future<List<String>> listBranches(String pipelineId) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    return const [
      'main',
      'develop',
      'feature/login',
      'feature/payments',
      'release/1.4',
      'hotfix/crash-on-start',
    ];
  }

  // REQ-UI-064 AC-005: every offline demo pipeline resolves both the `mock`
  // and `default` profiles, mirroring the live demo workspace's
  // `agent-dialogue.mock.binding.yaml` / `agent-dialogue.default.binding.yaml`
  // pair -- so the launcher's binding-profile selector is exercisable in the
  // offline build too.
  @override
  Future<List<String>> listBindingProfiles(String pipelineId) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return const ['default', 'mock'];
  }

  @override
  Future<String?> triggerPipeline(
    String pipelineId, {
    Map<String, String> inputs = const {},
    String? bindingProfile,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    // REQ-BUG-013 AC-007/task-08: mint a fresh, session-unique run id --
    // distinct from every seeded/ticker id (prefix `demo-run-l`, distinct
    // from `demo-run-` seeded ids and `demo-run-ticker...`) -- and publish it
    // on the cross-fake relay so `DemoRunningPipelinesApiService` can drive
    // its lifecycle (running -> completed), which is what lets the caller's
    // `LaunchedRunsRegistry` entry raise the "Run finished" toast once it
    // does.
    _demoLaunchedRunSeq++;
    final runId =
        'demo-run-l${_demoLaunchedRunSeq.toString().padLeft(7, '0')}';
    final launched = LaunchedDemoRun(
      runId: runId,
      pipelineId: pipelineId,
    );
    // REQ-UI-102 AC-5: registers the run so the returned id resolves against
    // the monitor fake instead of the launch-to-monitor handoff landing on a
    // run id the demo monitor has never heard of (see
    // `DemoLaunchedRunRegistry`'s own note). Registered before the relay
    // publish so the monitor already knows the run by the time any listener
    // reacts to it.
    DemoLaunchedRunRegistry.instance.register(launched);
    demoLaunchedRuns.add(launched);
    return runId;
  }
}
