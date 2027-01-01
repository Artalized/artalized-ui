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

// Discriminated union representing the current pending draft content for an
// active HITL node run. Published by the server via `node_run.draft` (initial
// read response to `node_run.draft.get`) and `draft_updated` (live push)
// WebSocket events defined in REQ-SERVER-022.
//
// The `type` field in the wire JSON selects the variant:
//   "variables"  → [VariablesDraft]  key/value pairs from the agent
//   "file"       → [FileDraft]       a file path and its full content
//   "json_blob"  → [JsonBlobDraft]   an arbitrary JSON structure
sealed class HitlDraft {
  const HitlDraft({required this.nodeRunId});

  // Per-run execution id matching the enclosing `node_run_id` event field.
  // Used by the controller to map the draft back to the stable DAG node id.
  final String nodeRunId;

  factory HitlDraft.fromJson(Map<String, dynamic> json,
      {required String nodeRunId}) {
    final type = json['type'] as String;
    return switch (type) {
      'variables' => VariablesDraft(
          nodeRunId: nodeRunId,
          variables: (json['variables'] as Map<dynamic, dynamic>).map(
            (k, v) => MapEntry(k as String, v?.toString() ?? ''),
          ),
        ),
      'file' => FileDraft(
          nodeRunId: nodeRunId,
          path: json['path'] as String,
          mimeType: json['mime_type'] as String?,
          content: json['content'] as String?,
        ),
      'json_blob' => JsonBlobDraft(
          nodeRunId: nodeRunId,
          data: json['blob'],
        ),
      _ => throw ArgumentError('Unknown HitlDraft type: $type'),
    };
  }
}

// Draft expressed as an ordered set of key/value pairs (AC-004 "variables").
// Rendered as a two-column key | value table.
@immutable
final class VariablesDraft extends HitlDraft {
  const VariablesDraft({
    required super.nodeRunId,
    required this.variables,
  });

  final Map<String, String> variables;
}

// Draft expressed as a file path (AC-004 "file").
// The server wire format includes path, optional mime_type, and optional
// content (full file text when the server includes it).
@immutable
final class FileDraft extends HitlDraft {
  const FileDraft({
    required super.nodeRunId,
    required this.path,
    this.mimeType,
    this.content,
  });

  final String path;
  final String? mimeType;
  // Full file content as delivered by the server. May be null when the server
  // only sends a path reference without inline content.
  final String? content;
}

// Draft expressed as an arbitrary JSON structure (AC-004 "json_blob").
// Rendered as a collapsible JSON tree widget.
@immutable
final class JsonBlobDraft extends HitlDraft {
  const JsonBlobDraft({
    required super.nodeRunId,
    required this.data,
  });

  // May be a Map, List, String, num, bool, or null.
  final dynamic data;
}
