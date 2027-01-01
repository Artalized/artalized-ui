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

import '../models/node_overlay.dart';
import '../models/review_report.dart';
import '../models/stub_run_report.dart';

// REQ-PIPELINE-071 AC-011/AC-012 (UI surface): [PipelineEditorApiService
// .readPipeline]'s result carries the same best-effort `stub_run_warning`
// the server computes as part of the open trigger, so the editor can
// surface it without a second round trip — a second stub run per open
// would double AC-014's on-open latency budget for no benefit, since the
// server already ran one as part of `pipeline.read`.
//
// bug-011: the server no longer runs that stub before replying to
// `pipeline.read` -- it delivers the warning as an asynchronous follow-up
// so the read itself is never held hostage to a slow stub run. `readPipeline`
// gives that follow-up a short grace window; `stubRunWarning` is therefore
// null both when the pipeline stub-ran clean AND when the follow-up simply
// had not arrived yet -- the two are indistinguishable here, which matches
// the field's existing best-effort, never-blocking contract.
class PipelineReadResult {
  const PipelineReadResult({
    required this.yaml,
    this.stubRunWarning,
    this.readOnly = false,
    this.readOnlyReason,
    this.prefabTypes = const {},
    this.nodeOverlays = const {},
  });

  final String yaml;
  final String? stubRunWarning;

  // REQ-BUG-022: resolved engine `type` per prefab node id, as the server
  // computed it. Holds only prefab nodes the server could resolve; empty on an
  // older server or when every prefab is unresolvable.
  final Map<String, String> prefabTypes;

  // REQ-UI-119: the node ids the project's overlay on disk now changes, each
  // with its marker. Empty when the pipeline has no overlay, belongs to no pack,
  // or the server predates the field. Read-only display data: it is never part
  // of [yaml] and nothing here is written back.
  final Map<String, NodeOverlay> nodeOverlays;

  // True when the pipeline resolves to a first-party pack address, which the
  // server refuses to write back (no workspace-owned copy exists for a
  // write to land in). Missing on an older server reads as false.
  final bool readOnly;
  final String? readOnlyReason;
}

class WorkspaceEntry {
  const WorkspaceEntry({required this.name, required this.kind});

  final String name;

  // "file" or "dir"
  final String kind;
}

class WorkspaceBrowseResult {
  const WorkspaceBrowseResult({required this.path, required this.entries});

  // Directory path relative to the workspace root ("" for root).
  final String path;
  final List<WorkspaceEntry> entries;
}

// REQ-UI-068 AC-001/AC-002: one entry in the workspace's contract-listing
// dropdown. [description] is "" when the contract declares none.
class ContractInfo {
  const ContractInfo({required this.name, required this.description});

  final String name;
  final String description;
}

// REQ-UI-107: one binding file a pack pipeline ships, as the server's
// `pipeline.bindings.copy_targets` probe reports it. [exists] is true when the
// workspace already holds a file at [path].
class BindingCopyTarget {
  const BindingCopyTarget({
    required this.profile,
    required this.path,
    required this.exists,
  });

  final String profile;
  final String path;
  final bool exists;
}

// REQ-UI-104: outcome of `pipeline.validate`, which runs `pipeline.write`'s
// validation without writing. [message] and [code] are set only when
// [valid] is false.
class PipelineValidationResult {
  const PipelineValidationResult({
    required this.valid,
    this.message,
    this.code,
  });

  final bool valid;
  final String? message;
  final String? code;
}

abstract class PipelineEditorApiService {
  // REQ-UI-107: probes the binding files [sourcePipelineConfig] ships.
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  );

  // REQ-UI-107: copies those binding files into the workspace; returns the
  // written paths.
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  );

  // REQ-PIPELINE-071 AC-011/AC-012: the returned [PipelineReadResult] carries
  // the open trigger's best-effort `stub_run_warning` alongside the yaml, so
  // the editor can surface it without invoking a second stub run.
  Future<PipelineReadResult> readPipeline(
      String workspace, String pipelineConfig);

  // REQ-PIPELINE-071 AC-011/AC-012: returns the save trigger's best-effort
  // `stub_run_warning`, or null when the pipeline stub-ran clean. A plain
  // nullable String rather than a wrapper type, since a write has nothing
  // else to report back beyond confirmation.
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml);

  // REQ-UI-104: re-run the save-time checks (`pipeline.validate`) against
  // [yaml] without writing it. The fix helper uses this after an apply to
  // report whether the schema error is really gone.
  Future<PipelineValidationResult> validatePipeline(
      String workspace, String pipelineConfig, String yaml);

  // REQ-PIPELINE-013 AC-003': run the pipeline tree reviewer against the
  // saved pipeline file. Server returns canonical JSON which this layer
  // parses into a [ReviewReport]. Returns null when invocation fails so
  // the caller can choose how to surface the failure.
  Future<ReviewReport?> reviewPipeline(
      String workspace, String pipelineConfig);

  // REQ-PIPELINE-071 AC-011: on-demand stubbed run, reachable from the UI on
  // the same terms as the CLI's `stub-run` subcommand and the CI enumeration
  // gate. Server returns canonical JSON which this layer parses into a
  // [StubRunReport]. Returns null when invocation fails so the caller can
  // choose how to surface the failure (mirrors [reviewPipeline]).
  Future<StubRunReport?> stubRunPipeline(
      String workspace, String pipelineConfig);

  // REQ-UI-022 AC-001/AC-002: list workspace directory contents via the
  // server-side filesystem browser. [path] is relative to the workspace
  // root; omit or pass "" to list the root.
  Future<WorkspaceBrowseResult> browseWorkspace(String projectId, String path);

  // REQ-UI-026 AC-001/AC-004: return the models map from
  // `.artalized/config.json` in the given workspace. Returns an empty map
  // when the file is absent, has no `models` key, or `models` is empty so
  // the caller can distinguish "no models configured" without throwing.
  Future<Map<String, String>> readArtializedModels(String workspace);

  // REQ-UI-042: return the gateable top-level keys of `.artalized/config.json`
  // in the given workspace, mapped to their detected JSON scalar kind
  // (`boolean` | `number` | `string`). The reserved `models` section and any
  // non-scalar values are excluded. Returns an empty map when the file is
  // absent or declares no scalar keys so the caller can render the
  // "No config keys defined" empty state without throwing.
  Future<Map<String, String>> readArtializedConfigKeys(String workspace);

  // REQ-UI-068 AC-001: list the contracts deployed in the given workspace
  // (server-populated, not a hardcoded list) so the Contract field's dropdown
  // can offer every contract a `contract:` field could resolve. Returns an
  // empty list on error so the caller degrades to free-typed-only entry
  // rather than throwing.
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace);
}

// REQ-UI-079 AC-001: the code the editor branches on to distinguish a
// first-party pack write refusal from any other pipeline.write_error.
const String packIsFirstPartyWriteErrorCode = 'pack_is_first_party';

class PipelineEditorApiException implements Exception {
  PipelineEditorApiException(this.message, {this.code});

  final String message;

  // The server's `pipeline.write_error` `code` when the server sent one;
  // null otherwise (e.g. a plain `error` message, or an exception raised
  // locally rather than by a server response).
  final String? code;

  @override
  String toString() => 'PipelineEditorApiException: $message';
}
