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

// REQ-UI-136: the kind of page the main area opens on top of the rail's
// destinations (`WorkbenchDestination`). The workbench shows one page at a
// time, opened in place; there are no tabs.
enum WorkbenchPageKind {
  runMonitor,
  pipelineEditor;

  /// REQ-UI-087 AC-004: true for the page kind no compact surface can show
  /// (`pipelineEditor`) -- the single predicate `WorkbenchPageBodyBuilder` and
  /// `CompactShell` both read.
  bool get isDesktopOnly => this == WorkbenchPageKind.pipelineEditor;
}

/// A run monitor or pipeline editor page.
///
/// [id] is stable and derived from [kind] plus the page's entity id (run or
/// pipeline) via [WorkbenchPage.idFor] -- never from [title], which can change
/// (a run's pipeline name resolving from a placeholder). The controller matches
/// purely on [id], so asking for the page already shown opens nothing new.
@immutable
class WorkbenchPage {
  const WorkbenchPage({
    required this.id,
    required this.kind,
    required this.title,
    this.pipelineId,
    this.runId,
    this.nodeId,
  });

  final String id;
  final WorkbenchPageKind kind;
  final String title;
  final String? pipelineId;
  final String? runId;

  /// The node a `runMonitor` page focuses when it opens, forwarded to
  /// `PipelineMonitorScreen.initialNodeId`. The monitor keeps it in step with
  /// its node selection (REQ-UI-099 bug-007), so going back to a run, or
  /// relaunching on it, reopens the node it was left on. Not part of [idFor].
  final String? nodeId;

  /// This page with its focused node replaced by [nodeId]; null clears it.
  WorkbenchPage withNodeId(String? nodeId) => WorkbenchPage(
    id: id,
    kind: kind,
    title: title,
    pipelineId: pipelineId,
    runId: runId,
    nodeId: nodeId,
  );

  /// Derives the stable [id] of the [kind] page for this entity. Precedence
  /// (runId, then pipelineId) matches the most specific entity a kind carries.
  static String idFor({
    required WorkbenchPageKind kind,
    String? runId,
    String? pipelineId,
  }) {
    final entityId = runId ?? pipelineId;
    return entityId == null ? kind.name : '${kind.name}:$entityId';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'id': id,
    'kind': kind.name,
    'title': title,
    'pipelineId': pipelineId,
    'runId': runId,
    'nodeId': nodeId,
  };

  /// The page persisted as [map], or null when it carries no usable `id` or
  /// `kind`: a page pointing nowhere is never fabricated.
  static WorkbenchPage? fromMap(Map<String, dynamic> map) {
    final id = map['id'];
    final kind = WorkbenchPageKind.values.asNameMap()[map['kind']];
    if (id is! String || id.isEmpty || kind == null) return null;
    String? text(String key) => map[key] is String ? map[key] as String : null;
    return WorkbenchPage(
      id: id,
      kind: kind,
      title: text('title') ?? '',
      pipelineId: text('pipelineId'),
      runId: text('runId'),
      nodeId: text('nodeId'),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkbenchPage &&
          id == other.id &&
          kind == other.kind &&
          title == other.title &&
          pipelineId == other.pipelineId &&
          runId == other.runId &&
          nodeId == other.nodeId;

  @override
  int get hashCode => Object.hash(id, kind, title, pipelineId, runId, nodeId);
}
