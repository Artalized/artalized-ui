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

// REQ-PIPELINE-071 AC-004/AC-006: outcome of driving one enumerated path.
// Mirrors `PathResult.to_dict()` (pipeline/artalized_pipeline/stub_run.py).
@immutable
class StubRunPathResult {
  const StubRunPathResult({
    required this.pathId,
    required this.forcedNodeId,
    required this.status,
    this.error,
  });

  final String pathId;
  final String forcedNodeId;
  final String status; // "pass" | "fail"
  final String? error;

  bool get passed => status == 'pass';

  factory StubRunPathResult.fromJson(Map<String, dynamic> json) {
    return StubRunPathResult(
      pathId: json['path_id'] as String? ?? '',
      forcedNodeId: json['forced_node_id'] as String? ?? '',
      status: json['status'] as String? ?? '',
      error: json['error'] as String?,
    );
  }
}

// REQ-PIPELINE-071 AC-006: a declared branch/channel no enumerated path's
// simulation ever fired. Mirrors `UnreachableBranch.to_dict()`.
@immutable
class StubRunUnreachableBranch {
  const StubRunUnreachableBranch({
    required this.nodeId,
    required this.channel,
  });

  final String nodeId;
  final String channel;

  factory StubRunUnreachableBranch.fromJson(Map<String, dynamic> json) {
    return StubRunUnreachableBranch(
      nodeId: json['node_id'] as String? ?? '',
      channel: json['channel'] as String? ?? '',
    );
  }
}

// REQ-PIPELINE-071 AC-011 (UI surface): full result of a stubbed run,
// requested on demand from the editor (mirroring the CLI's `stub-run`
// subcommand and the CI enumeration gate) or read back from the implicit
// open/save triggers. Wraps the canonical JSON exposed by the server's
// `stub_run_pipeline` message / `StubRunReport.to_dict()`.
@immutable
class StubRunReport {
  const StubRunReport({
    required this.ok,
    required this.pathCount,
    required this.coveredPathCount,
    required this.paths,
    required this.unreachableBranches,
    required this.nonDerivableFanouts,
  });

  final bool ok;
  final int pathCount;
  final int coveredPathCount;
  final List<StubRunPathResult> paths;
  final List<StubRunUnreachableBranch> unreachableBranches;
  final List<String> nonDerivableFanouts;

  List<StubRunPathResult> get failingPaths =>
      paths.where((p) => !p.passed).toList();

  // True when the run has nothing at all to report — every path passed, no
  // unreachable branch, no non-derivable fan-out.
  bool get isClean =>
      ok && unreachableBranches.isEmpty && nonDerivableFanouts.isEmpty;

  factory StubRunReport.fromJson(Map<String, dynamic> json) {
    final pathsRaw = (json['paths'] as List<dynamic>? ?? const []);
    final unreachableRaw =
        (json['unreachable_branches'] as List<dynamic>? ?? const []);
    final nonDerivableRaw =
        (json['non_derivable_fanouts'] as List<dynamic>? ?? const []);
    return StubRunReport(
      ok: json['ok'] as bool? ?? false,
      pathCount: (json['path_count'] as num?)?.toInt() ?? 0,
      coveredPathCount: (json['covered_path_count'] as num?)?.toInt() ?? 0,
      paths: pathsRaw
          .map((e) => StubRunPathResult.fromJson(e as Map<String, dynamic>))
          .toList(),
      unreachableBranches: unreachableRaw
          .map((e) =>
              StubRunUnreachableBranch.fromJson(e as Map<String, dynamic>))
          .toList(),
      nonDerivableFanouts: nonDerivableRaw.map((e) => e.toString()).toList(),
    );
  }
}
