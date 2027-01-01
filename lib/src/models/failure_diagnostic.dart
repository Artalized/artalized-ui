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

import 'package:flutter/foundation.dart';

// REQ-PIPELINE-072: the composed failed-node diagnostic payload -- a
// terminally failed node's declared input/output contract beside the
// values the run actually observed, plus the capabilities it was granted
// stated as a fixed boundary. Composed exactly once by the engine
// (`pipeline/artalized_pipeline/failure_diagnostic.py`) and persisted as a
// JSON blob on the node_run's `failure_diagnostic` column; this model only
// parses and renders the already-composed facts, it never re-derives them.
@immutable
class DeclaredField {
  const DeclaredField({
    required this.name,
    required this.type,
    required this.required,
    required this.observed,
    required this.supplied,
  });

  final String name;
  final String type;
  final bool required;
  // The value the run actually supplied (input) or produced (output), or
  // null when nothing was observed. `supplied` distinguishes "observed an
  // empty string" from "nothing observed at all".
  final String? observed;
  final bool supplied;

  factory DeclaredField.fromJson(Map<String, dynamic> json) {
    return DeclaredField(
      name: json['name'] as String? ?? '',
      type: json['type'] as String? ?? '',
      required: json['required'] as bool? ?? false,
      observed: json['observed']?.toString(),
      supplied: json['supplied'] as bool? ?? false,
    );
  }
}

@immutable
class FailureDiagnostic {
  const FailureDiagnostic({
    required this.nodeId,
    this.nodeType,
    this.declaredInputs = const [],
    this.declaredOutputs = const [],
    this.grantedCapabilities = const [],
    this.capabilityBoundaryNote,
    this.configurationFinding = false,
    this.configurationFindingDetail,
    this.failureClass,
  });

  final String nodeId;
  final String? nodeType;
  final List<DeclaredField> declaredInputs;
  final List<DeclaredField> declaredOutputs;
  final List<String> grantedCapabilities;
  final String? capabilityBoundaryNote;
  // AC-002: a failure attributable to a capability the node was never
  // granted -- reported as a configuration finding rather than something
  // Agent Watchdog recovery was even attempted against.
  final bool configurationFinding;
  final String? configurationFindingDetail;
  // REQ-PIPELINE-113: the failure's named class -- one of the environmental
  // classes (`tool_permission_denied`, `assistant_login_missing`,
  // `git_remote_unavailable`, `sandbox_refusal`) or `code_or_definition`.
  // Null for a payload persisted before the class existed.
  final String? failureClass;

  static List<DeclaredField> _fields(dynamic raw) {
    if (raw is! List) {
      return const [];
    }
    return raw
        .whereType<Map<String, dynamic>>()
        .map(DeclaredField.fromJson)
        .toList(growable: false);
  }

  factory FailureDiagnostic.fromJson(Map<String, dynamic> json) {
    return FailureDiagnostic(
      nodeId: json['node_id'] as String? ?? '',
      nodeType: json['node_type'] as String?,
      declaredInputs: _fields(json['declared_inputs']),
      declaredOutputs: _fields(json['declared_outputs']),
      grantedCapabilities:
          (json['granted_capabilities'] as List?)
              ?.map((e) => e.toString())
              .toList(growable: false) ??
          const [],
      capabilityBoundaryNote: json['capability_boundary_note'] as String?,
      configurationFinding: json['configuration_finding'] as bool? ?? false,
      configurationFindingDetail:
          json['configuration_finding_detail'] as String?,
      failureClass: json['failure_class'] as String?,
    );
  }

  // Parses the raw JSON string stored on a `runs.get` node_run entry's
  // `failure_diagnostic` field. Returns null when absent (a successful node
  // run, or a row predating this column) or malformed -- a diagnostic
  // parse failure must never break rendering the rest of the failed-node
  // view.
  static FailureDiagnostic? tryParse(dynamic rawFailureDiagnostic) {
    if (rawFailureDiagnostic is! String || rawFailureDiagnostic.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(rawFailureDiagnostic);
      if (decoded is Map<String, dynamic>) {
        return FailureDiagnostic.fromJson(decoded);
      }
    } catch (_) {
      // Malformed payload -- degrade to "no diagnostic available" rather
      // than throwing out of a build method.
    }
    return null;
  }
}
