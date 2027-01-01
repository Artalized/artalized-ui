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

// Severity tag carried on every [ReviewFinding] (REQ-PIPELINE-013 AC-002).
//
// String values match the canonical JSON emitted by the pipeline reviewer's
// `Report.to_dict()`, so a `severity` field can be deserialised by name
// without any conversion table.
enum ReviewSeverity { fatal, warning, info, unknown }

ReviewSeverity reviewSeverityFromString(String value) {
  switch (value) {
    case 'fatal':
      return ReviewSeverity.fatal;
    case 'warning':
      return ReviewSeverity.warning;
    case 'info':
      return ReviewSeverity.info;
    default:
      return ReviewSeverity.unknown;
  }
}

// One observation produced by the reviewer. Shape mirrors the JSON envelope
// returned by the server's `review_pipeline` message, with [nodeId] left
// nullable for findings that aren't tied to a specific node.
@immutable
class ReviewFinding {
  const ReviewFinding({
    required this.severity,
    required this.category,
    required this.message,
    required this.path,
    this.nodeId,
  });

  final ReviewSeverity severity;
  final String category;
  final String message;
  final String path;
  final String? nodeId;

  factory ReviewFinding.fromJson(Map<String, dynamic> json) {
    return ReviewFinding(
      severity: reviewSeverityFromString(json['severity'] as String? ?? ''),
      category: json['category'] as String? ?? '',
      message: json['message'] as String? ?? '',
      path: json['path'] as String? ?? '',
      nodeId: json['node_id'] as String?,
    );
  }
}

// Full review report for a pipeline tree. Wraps the canonical JSON exposed
// by the server's `review_pipeline` message.
@immutable
class ReviewReport {
  const ReviewReport({
    required this.rootPipeline,
    required this.pipelinesVisited,
    required this.findings,
    required this.fatalCount,
    required this.warningCount,
    required this.infoCount,
  });

  final String rootPipeline;
  final List<String> pipelinesVisited;
  final List<ReviewFinding> findings;
  final int fatalCount;
  final int warningCount;
  final int infoCount;

  int get totalCount => findings.length;

  // Findings tied to a specific node, keyed by `node_id`. Used by the canvas
  // to badge offending nodes inline.
  Map<String, List<ReviewFinding>> findingsByNodeId() {
    final byNode = <String, List<ReviewFinding>>{};
    for (final finding in findings) {
      final id = finding.nodeId;
      if (id == null) continue;
      byNode.putIfAbsent(id, () => []).add(finding);
    }
    return byNode;
  }

  factory ReviewReport.fromJson(Map<String, dynamic> json) {
    final findingsRaw = (json['findings'] as List<dynamic>? ?? const []);
    final summary = (json['summary'] as Map<String, dynamic>? ?? const {});
    final visitedRaw = (json['pipelines_visited'] as List<dynamic>? ?? const []);
    return ReviewReport(
      rootPipeline: json['root_pipeline'] as String? ?? '',
      pipelinesVisited: visitedRaw.map((e) => e.toString()).toList(),
      findings: findingsRaw
          .map((e) => ReviewFinding.fromJson(e as Map<String, dynamic>))
          .toList(),
      fatalCount: (summary['fatal'] as num?)?.toInt() ?? 0,
      warningCount: (summary['warning'] as num?)?.toInt() ?? 0,
      infoCount: (summary['info'] as num?)?.toInt() ?? 0,
    );
  }
}
