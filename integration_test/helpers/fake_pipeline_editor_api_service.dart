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

// REQ-UI-086: shared fake for tests that only need `readPipeline` to serve a
// fixed YAML string per `pipelineConfig` -- the docked launch panel's explain
// header and topology preview are derived from that text
// (`PipelineLaunchSummary.fromYaml`). Every other method throws
// `UnimplementedError`: none of the launch-panel surfaces call them, and a
// throw makes a stray call (e.g. a future feature accidentally wiring in
// save/review) fail loudly in the test that exercises it rather than
// silently returning a placeholder.
class FakePipelineEditorApiService implements PipelineEditorApiService {

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <BindingCopyTarget>[];

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async => const <String>[];
  FakePipelineEditorApiService({
    Map<String, String>? yamlByPipelineConfig,
    this.shouldFail = false,
    Set<String>? readOnlyConfigs,
    this.readOnlyReason = 'This pipeline belongs to a first-party pack.',
  })  : _yamlByPipelineConfig = yamlByPipelineConfig ?? const {},
        _readOnlyConfigs = readOnlyConfigs ?? const {};

  final Map<String, String> _yamlByPipelineConfig;
  final bool shouldFail;

  // REQ-UI-102 AC-1: `pipelineConfig` values [readPipeline] serves with
  // `readOnly: true`, mirroring the server's `read_only` field for a
  // first-party pack address.
  final Set<String> _readOnlyConfigs;
  final String? readOnlyReason;

  int readCount = 0;
  final List<String> readPipelineConfigs = [];

  // REQ-UI-102: writes recorded by `pipelineConfig`, so a test that DOES
  // exercise a write (e.g. the pipelines table's New pipeline action) can
  // assert on it without needing its own bespoke fake.
  final Map<String, String> _writtenByPipelineConfig = {};
  String? writtenYaml(String pipelineConfig) =>
      _writtenByPipelineConfig[pipelineConfig];

  @override
  Future<PipelineReadResult> readPipeline(
    String workspace,
    String pipelineConfig,
  ) async {
    readCount++;
    readPipelineConfigs.add(pipelineConfig);
    if (shouldFail) {
      throw PipelineEditorApiException('injected read failure');
    }
    final yaml = _yamlByPipelineConfig[pipelineConfig];
    if (yaml == null) {
      throw PipelineEditorApiException(
        'no fixture yaml registered for $pipelineConfig',
      );
    }
    return PipelineReadResult(
      yaml: yaml,
      readOnly: _readOnlyConfigs.contains(pipelineConfig),
      readOnlyReason:
          _readOnlyConfigs.contains(pipelineConfig) ? readOnlyReason : null,
    );
  }

  @override
  Future<String?> writePipeline(
    String workspace,
    String pipelineConfig,
    String yaml,
  ) async {
    _writtenByPipelineConfig[pipelineConfig] = yaml;
    return null;
  }

  @override
  Future<PipelineValidationResult> validatePipeline(
          String workspace, String pipelineConfig, String yaml) async =>
      const PipelineValidationResult(valid: true);

  @override
  Future<ReviewReport?> reviewPipeline(
    String workspace,
    String pipelineConfig,
  ) =>
      throw UnimplementedError(
        'reviewPipeline is not exercised by the launch-panel surface',
      );

  @override
  Future<StubRunReport?> stubRunPipeline(
    String workspace,
    String pipelineConfig,
  ) =>
      throw UnimplementedError(
        'stubRunPipeline is not exercised by the launch-panel surface',
      );

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
    String projectId,
    String path,
  ) async =>
      WorkspaceBrowseResult(path: path, entries: const []);

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) =>
      throw UnimplementedError(
        'readArtializedModels is not exercised by the launch-panel surface',
      );

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) =>
      throw UnimplementedError(
        'readArtializedConfigKeys is not exercised by the launch-panel '
        'surface',
      );

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) =>
      throw UnimplementedError(
        'readWorkspaceContracts is not exercised by the launch-panel surface',
      );
}
