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

// REQ-UI-119: which node configuration a project overlay set. The server sends
// one marker per AI-invoking node an overlay changed -- `overlay` on a `runs.dag`
// node (the overlay the run applied) and the `node_overlays` map on
// `pipeline.read_ok` (the overlay on disk now). The marker is display data
// only: it is held beside the editor's pipeline model, never inside it, so no
// save path can write an overlay value into a pipeline file.

// One overlaid field of one node. [entry] is the overlay entry that set the
// value (`tools` for the pipeline level, `nodes.<id>.tools` for a node) and
// [isNodeLevel] its level. [base] is what the pack declared for the node, null
// when it declared nothing; [effective] is what the node runs with.
@immutable
class OverlayFieldChange {
  const OverlayFieldChange({
    required this.field,
    required this.entry,
    required this.isNodeLevel,
    required this.base,
    required this.effective,
  });

  final String field;
  final String entry;
  final bool isNodeLevel;
  final List<String>? base;
  final List<String>? effective;

  static List<String>? _values(Object? raw) => raw is List
      ? raw.whereType<String>().toList(growable: false)
      : null;

  factory OverlayFieldChange.fromJson(Map<String, dynamic> json) {
    return OverlayFieldChange(
      field: json['field'] as String? ?? '',
      entry: json['entry'] as String? ?? '',
      isNodeLevel: json['scope'] == 'node',
      base: _values(json['base']),
      effective: _values(json['effective']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OverlayFieldChange &&
      other.field == field &&
      other.entry == entry &&
      other.isNodeLevel == isNodeLevel &&
      listEquals(other.base, base) &&
      listEquals(other.effective, effective);

  @override
  int get hashCode =>
      Object.hash(field, entry, isNodeLevel, Object.hashAll(base ?? const []),
          Object.hashAll(effective ?? const []));
}

// The marker of one node: the overlay [file] and every field it changed.
@immutable
class NodeOverlay {
  const NodeOverlay({required this.file, required this.changes});

  final String file;
  final List<OverlayFieldChange> changes;

  // Null for a missing or malformed value, so a payload from a server that
  // predates the field marks nothing instead of failing the read.
  static NodeOverlay? tryParse(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final changes = ((raw['changes'] as List<dynamic>?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(OverlayFieldChange.fromJson)
        .toList(growable: false);
    if (changes.isEmpty) return null;
    return NodeOverlay(file: raw['file'] as String? ?? '', changes: changes);
  }

  // The `node_overlays` map of a `pipeline.read_ok` reply, keyed by node id.
  static Map<String, NodeOverlay> parseByNode(Object? raw) {
    final byNode = <String, NodeOverlay>{};
    if (raw is Map) {
      raw.forEach((nodeId, value) {
        final overlay = tryParse(value);
        if (nodeId is String && overlay != null) byNode[nodeId] = overlay;
      });
    }
    return byNode;
  }

  @override
  bool operator ==(Object other) =>
      other is NodeOverlay &&
      other.file == file &&
      listEquals(other.changes, changes);

  @override
  int get hashCode => Object.hash(file, Object.hashAll(changes));
}
