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

// REQ-UI-104: models for the editor fix helper. The wire values and the
// `proposal` JSON shape are defined by the `editor-fix-helper` pack pipeline
// (packs/artalized/pipelines/editor-fix-helper.yaml); this file only mirrors
// them and holds no fix logic -- every fix is proposed and applied by the
// pipeline through the public server API.

/// The error classes the helper accepts as its `error_class` input.
enum FixHelperErrorClass {
  schemaValidation('schema_validation'),
  malformedMappingJson('malformed_mapping_json'),
  invalidEdgeTarget('invalid_edge_target'),
  readOnlyPack('read_only_pack');

  const FixHelperErrorClass(this.wireValue);

  final String wireValue;

  static FixHelperErrorClass? fromWire(String? value) {
    for (final candidate in values) {
      if (candidate.wireValue == value) return candidate;
    }
    return null;
  }
}

/// One surfaced editor error plus the file it concerns, as the pipeline's
/// external inputs.
class FixHelperRequest {
  const FixHelperRequest({
    required this.errorClass,
    required this.errorMessage,
    required this.targetPath,
    this.document = '',
    this.fieldHint = '',
  });

  final FixHelperErrorClass errorClass;
  final String errorMessage;

  /// Workspace-relative file the fix writes to.
  final String targetPath;

  /// Unsaved in-memory content to fix; empty means "read [targetPath] from
  /// disk".
  final String document;

  /// Optional node id or finding path from the review finding.
  final String fieldHint;

  Map<String, String> toInputs() => {
        'error_class': errorClass.wireValue,
        'error_message': errorMessage,
        'target_path': targetPath,
        'document': document,
        'field_hint': fieldHint,
      };
}

class FixHelperProposalFormatException implements Exception {
  FixHelperProposalFormatException(this.message);

  final String message;

  @override
  String toString() => 'FixHelperProposalFormatException: $message';
}

/// The `proposal` JSON the pipeline's `render` step emits and the `review`
/// gate presents.
class FixProposal {
  const FixProposal({
    required this.errorClass,
    required this.error,
    required this.file,
    required this.field,
    required this.summary,
    required this.rationale,
    required this.diff,
    required this.writeDiff,
    required this.proposedContent,
    required this.baseSha256,
    required this.edited,
  });

  final String errorClass;

  /// The error text the proposal answers (wire key `error_message`).
  final String error;
  final String file;
  final String field;
  final String summary;
  final String rationale;

  /// The fix itself: `document` to proposed.
  final String diff;

  /// What will actually land on disk: current file to proposed. Differs from
  /// [diff] only when the editor handed over unsaved edits.
  final String writeDiff;
  final String proposedContent;
  final String baseSha256;

  /// True when [proposedContent] is a user edit rather than the agent's.
  final bool edited;

  factory FixProposal.fromJson(Map<String, dynamic> json) {
    String text(String key) => (json[key] as String?) ?? '';
    return FixProposal(
      errorClass: text('error_class'),
      error: text('error_message'),
      file: text('file'),
      field: text('field'),
      summary: text('summary'),
      rationale: text('rationale'),
      diff: text('diff'),
      writeDiff: text('write_diff'),
      proposedContent: text('proposed_content'),
      baseSha256: text('base_sha256'),
      edited: json['edited'] == true,
    );
  }

  /// Parses the review subject text; throws
  /// [FixHelperProposalFormatException] when it is not a proposal object.
  factory FixProposal.parse(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FixHelperProposalFormatException(
          'proposal is not valid JSON: ${error.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw FixHelperProposalFormatException('proposal is not a JSON object');
    }
    // The review gate's `in_band_output` is the render node's whole stored
    // output, so on the wire the proposal arrives wrapped as
    // `{"proposal": "<proposal JSON>"}`.
    final wrapped = decoded['proposal'];
    if (wrapped is String && !decoded.containsKey('error_class')) {
      return FixProposal.parse(wrapped);
    }
    return FixProposal.fromJson(decoded);
  }
}

/// The result of an applied fix. Re-validation in the editor is
/// authoritative, so [revalidation] is the pipeline's own report only when
/// the server exposed one, otherwise null.
class FixApplyOutcome {
  const FixApplyOutcome({
    required this.applied,
    required this.file,
    this.revalidation,
  });

  final bool applied;
  final String file;
  final String? revalidation;
}
