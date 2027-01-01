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

import '../models/fix_helper.dart';
import '../models/review_report.dart';
import 'pipeline_editor_api_service.dart';

// REQ-UI-104: pure mapping from a surfaced editor error to the helper's
// request. Kept free of widgets and controllers so every error class is unit
// tested without mounting the editor.

const String _schemaFailurePrefix = 'Schema validation failed:';
const String _llmMappingPath = '.artalized/llm_model_mapping.json';
final RegExp _mappingFileToken = RegExp(r'[\w./-]*mapping\.json');

/// True when [details] is the save-time schema rejection.
bool isSchemaValidationFailure(Object? details) =>
    details is PipelineEditorApiException &&
    details.message.startsWith(_schemaFailurePrefix);

/// Request for a save-time schema failure, or null when [details] is not one.
FixHelperRequest? fixHelperRequestForSchemaError(
  Object? details, {
  required String pipelineConfig,
  required String document,
}) {
  if (!isSchemaValidationFailure(details)) return null;
  return FixHelperRequest(
    errorClass: FixHelperErrorClass.schemaValidation,
    errorMessage: (details as PipelineEditorApiException).message,
    targetPath: pipelineConfig,
    document: document,
  );
}

/// Request for a fatal review finding, or null when the finding is not one of
/// the classes the helper handles. The document is left empty so the pack
/// reads the file from disk.
FixHelperRequest? fixHelperRequestForFinding(
  ReviewFinding finding, {
  required String pipelineConfig,
}) {
  if (finding.severity != ReviewSeverity.fatal) return null;
  final mappingPath = _mappingPathOf(finding.message);
  if (mappingPath != null) {
    return FixHelperRequest(
      errorClass: FixHelperErrorClass.malformedMappingJson,
      errorMessage: finding.message,
      targetPath: mappingPath,
    );
  }
  if (finding.category == 'broken-reference' &&
      finding.message.contains('references unknown node')) {
    return FixHelperRequest(
      errorClass: FixHelperErrorClass.invalidEdgeTarget,
      errorMessage: finding.message,
      targetPath: pipelineConfig,
      fieldHint: finding.nodeId ?? finding.path,
    );
  }
  return null;
}

/// Request for the read-only pack guard. [document] is the user's edited YAML
/// for a refused save, or the pack baseline for a read-only open.
FixHelperRequest fixHelperRequestForReadOnlyPack({
  required String message,
  required String copyTargetPath,
  required String document,
}) =>
    FixHelperRequest(
      errorClass: FixHelperErrorClass.readOnlyPack,
      errorMessage: message,
      targetPath: copyTargetPath,
      document: document,
    );

String? _mappingPathOf(String message) {
  final token = _mappingFileToken.firstMatch(message)?.group(0);
  if (token == null) return null;
  return token == 'llm_model_mapping.json' ? _llmMappingPath : token;
}
