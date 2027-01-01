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

import 'dart:convert';

import '../models/review_report.dart';

// REQ-UI-104: the editor errors the offline demo can raise, so every error
// class the fix helper handles is reachable without a server. The wording of
// each error is the real server's (`pipeline.write_error`, the pipeline
// reviewer, the engine's mapping error); only the trigger is simulated.
//
// The files mirror demo/pipelines/fix-helper-*-example.yaml. The schema
// targets carry a null `variables.tags` here rather than the demo pipelines'
// null `tools`: the editor re-serialises a saved graph and round-trips
// `variables:` verbatim but drops node keys it does not model, so only a
// `variables:` entry survives a save to be rejected.

const String demoFixHelperPipelineId = 'demo-editor-fix-helper';
const String demoFixHelperPipelineConfig =
    'artalized:pipelines/editor-fix-helper.yaml';

const String demoSchemaExamplePath =
    '.artalized/pipelines/fix-helper-schema-example.yaml';
const String demoEdgeExamplePath =
    '.artalized/pipelines/fix-helper-edge-example.yaml';
const String demoNonClearingExamplePath =
    '.artalized/pipelines/fix-helper-nonclearing-example.yaml';
const String demoMappingPath = '.artalized/pipelines/demo.mapping.json';

/// Present in the error text for the non-clearing example only; the helper
/// reacts by renaming the marker comment and nothing else.
const String demoNonClearingMarker = 'DEMO-NONCLEARING';

const String demoSchemaMessage =
    "Schema validation failed: None is not of type 'array'";

const String demoEdgeMessage =
    "node 'finish': param 'upstream_output' references unknown node 'ghost' "
    "in expression '\${nodes.ghost.output}'";

const String demoMappingMessage =
    'Malformed $demoMappingPath: Expecting property name enclosed in double '
    'quotes';

const String demoSchemaExampleYaml = '''
pipeline:
  id: fix-helper-schema-example
  variables:
    tags: null
  nodes:
    begin:
      uuid: f1c0de00-0001-4a5b-8c6d-7e8f90123456
      type: start
      run_lane: main
    announce:
      uuid: f1c0de00-0002-4a5b-8c6d-7e8f90123456
      type: script
      script: echo "[fix-helper-schema-example] announce ran"
''';

const String demoNonClearingExampleYaml = '''
# DEMO-NONCLEARING-OLD
pipeline:
  id: fix-helper-nonclearing-example
  variables:
    tags: null
  nodes:
    begin:
      uuid: f1c0de00-0021-4a5b-8c6d-7e8f90123456
      type: start
      run_lane: main
    announce:
      uuid: f1c0de00-0022-4a5b-8c6d-7e8f90123456
      type: script
      script: echo "[fix-helper-nonclearing-example] announce ran"
''';

const String demoEdgeExampleYaml = '''
pipeline:
  id: fix-helper-edge-example
  nodes:
    begin:
      uuid: f1c0de00-0011-4a5b-8c6d-7e8f90123456
      type: start
      run_lane: main
    finish:
      uuid: f1c0de00-0012-4a5b-8c6d-7e8f90123456
      type: script
      script: echo "[fix-helper-edge-example] finish ran"
      input:
        upstream_output: "\${nodes.ghost.output}"
''';

// A trailing comma: the one defect the helper knows how to repair.
const String demoMappingBroken =
    '{\n  "opus": "model-a",\n  "haiku": "model-b",\n}\n';

/// The files the demo editor and the demo fix helper share, seeded broken.
Map<String, String> demoEditorErrorFiles() => {
      demoSchemaExamplePath: demoSchemaExampleYaml,
      demoNonClearingExamplePath: demoNonClearingExampleYaml,
      demoEdgeExamplePath: demoEdgeExampleYaml,
      demoMappingPath: demoMappingBroken,
    };

/// The save-time schema rejection for [yaml], or null when it passes. The
/// non-clearing example's message carries [demoNonClearingMarker].
String? demoSchemaRejection(String pipelineConfig, String yaml) {
  if (!yaml.contains('tags: null')) return null;
  return pipelineConfig == demoNonClearingExamplePath
      ? '$demoSchemaMessage $demoNonClearingMarker'
      : demoSchemaMessage;
}

/// Fatal review findings the demo raises for [pipelineConfig]'s [yaml]: the
/// unknown-node reference, and (on the edge example, so one pipeline offers
/// both tiles) the malformed mapping file.
List<ReviewFinding> demoEditorFixFindings(
  String pipelineConfig,
  String yaml,
  Map<String, String> files,
) {
  final findings = <ReviewFinding>[];
  if (yaml.contains('\${nodes.ghost.output}')) {
    findings.add(const ReviewFinding(
      severity: ReviewSeverity.fatal,
      category: 'broken-reference',
      message: demoEdgeMessage,
      path: 'fix-helper-edge-example',
    ));
  }
  if (pipelineConfig == demoEdgeExamplePath && !_isValidJson(files[demoMappingPath])) {
    findings.add(const ReviewFinding(
      severity: ReviewSeverity.fatal,
      category: 'invalid-config',
      message: demoMappingMessage,
      path: demoMappingPath,
    ));
  }
  return findings;
}

bool _isValidJson(String? text) {
  if (text == null) return true;
  try {
    jsonDecode(text);
    return true;
  } on FormatException {
    return false;
  }
}
