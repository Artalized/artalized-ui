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

// REQ-BUG-013 AC-005 (EDIT-02): `DemoPipelineEditorApiService.reviewPipeline`
// used to return the same two findings for every pipeline, one naming a
// `build` node absent from most of them. This guards that every finding's
// `nodeId` (when non-null) actually names a node the reviewed pipeline
// declares, that different pipelines yield different findings, and that no
// finding names `build` unless the reviewed pipeline actually has one.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

Set<String> _nodeIdsOf(String yaml) {
  final doc = loadYaml(yaml);
  final pipeline = doc is YamlMap ? doc['pipeline'] : null;
  final nodes = pipeline is YamlMap ? pipeline['nodes'] : null;
  if (nodes is! YamlMap) return const {};
  return nodes.keys.map((key) => key.toString()).toSet();
}

void main() {
  test(
      'every review finding names only a node id present in the reviewed '
      "pipeline's own YAML", () async {
    final pipelineApi = DemoPipelineApiService();
    final editor = DemoPipelineEditorApiService();

    final configs = <String>{
      for (final pipeline
          in await pipelineApi.listPipelines('demo-project'))
        pipeline.pipelineConfig,
      for (final pipeline
          in await pipelineApi.listPipelines('demo-project-sandbox'))
        pipeline.pipelineConfig,
    };

    for (final config in configs) {
      final read = await editor.readPipeline('/tmp/demo-project', config);
      final nodeIds = _nodeIdsOf(read.yaml);
      final report = await editor.reviewPipeline('/tmp/demo-project', config);
      expect(report, isNotNull, reason: config);
      for (final finding in report!.findings) {
        final nodeId = finding.nodeId;
        if (nodeId == null) continue;
        expect(
          nodeIds.contains(nodeId),
          isTrue,
          reason:
              "finding '$nodeId' in $config is absent from that pipeline's "
              'own nodes: $nodeIds',
        );
      }
    }
  });

  test('reviewing two different pipelines yields different findings',
      () async {
    final editor = DemoPipelineEditorApiService();

    final development = await editor.reviewPipeline(
      '/tmp/demo-project',
      '.artalized/pipelines/development.yaml',
    );
    final sandbox = await editor.reviewPipeline(
      '/tmp/demo-project',
      '.artalized/pipelines/sandbox-hello.yaml',
    );

    expect(development, isNotNull);
    expect(sandbox, isNotNull);
    expect(development!.findings, isNot(equals(sandbox!.findings)));
  });

  test('no finding names build unless the pipeline has a build node',
      () async {
    final editor = DemoPipelineEditorApiService();

    final read = await editor.readPipeline(
      '/tmp/demo-project',
      '.artalized/pipelines/sandbox-hello.yaml',
    );
    expect(_nodeIdsOf(read.yaml).contains('build'), isFalse);

    final report = await editor.reviewPipeline(
      '/tmp/demo-project',
      '.artalized/pipelines/sandbox-hello.yaml',
    );
    expect(
      report!.findings.any((finding) => finding.nodeId == 'build'),
      isFalse,
    );
  });
}
