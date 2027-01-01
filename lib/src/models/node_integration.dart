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

import 'package:flutter/foundation.dart';

// REQ-PIPELINE-123: the watchdog patch integration a recovered node run
// carries, read from the public node-run `integration` object `runs.get` and
// `runs.dag` put on a node whose proven repair finding the server acted on
// (`{"status", "pipeline", "integration_run_id", "reason", "finding_path"}`).
// `status` is `started` (the integration run exists), `not_started` (the
// server decided against it; [reason] says why) or `starting` (claimed, the
// outcome not yet recorded).
@immutable
class NodeIntegration {
  const NodeIntegration({
    required this.status,
    required this.pipeline,
    this.integrationRunId,
    this.reason,
    this.findingPath,
  });

  static const started = 'started';
  static const notStarted = 'not_started';
  static const starting = 'starting';

  final String status;
  // The `<pack>:<id>` integration pipeline the watchdog block names.
  final String pipeline;
  // The started run's id; null unless [status] is [started].
  final String? integrationRunId;
  // Why the run was not started; null otherwise.
  final String? reason;
  final String? findingPath;

  // The integration pipeline's id without its pack prefix.
  String get pipelineName => pipeline.contains(':')
      ? pipeline.substring(pipeline.indexOf(':') + 1)
      : pipeline;

  // Null for an absent or non-object value (a node without an integration
  // row, or a server build that predates the field) and for an object that
  // names no status.
  static NodeIntegration? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final status = json['status'];
    if (status is! String) {
      return null;
    }
    return NodeIntegration(
      status: status,
      pipeline: json['pipeline'] as String? ?? '',
      integrationRunId: json['integration_run_id'] as String?,
      reason: json['reason'] as String?,
      findingPath: json['finding_path'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is NodeIntegration &&
      other.status == status &&
      other.pipeline == pipeline &&
      other.integrationRunId == integrationRunId &&
      other.reason == reason &&
      other.findingPath == findingPath;

  @override
  int get hashCode =>
      Object.hash(status, pipeline, integrationRunId, reason, findingPath);
}
