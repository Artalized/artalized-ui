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
import 'package:shared_preferences/shared_preferences.dart';

import 'workbench_location.dart';

// REQ-UI-082: modelled directly on `PipelineOverviewPreferences` -- one
// JSON blob per project through `shared_preferences`, typed state with
// `toMap`/`fromMap`, defaults on parse failure. Everything the workbench
// shell restores on relaunch (REQ-UI-136 last page, AC-006 sidebar/bottom
// panel geometry) lives in ONE blob rather than one key per setting, so the
// restore is atomic.
const double _defaultSidebarWidth = 280;
const double _defaultBottomPanelHeight = 220;
// REQ-UI-084 task-04: the editor's resizable inspector panel is not a shell
// region -- its geometry is owned by `PipelineEditorScreen`, not
// `WorkbenchShell` -- but it persists through this same one-blob-per-project
// store rather than a second preferences store.
const double _defaultEditorInspectorWidth = 320;

@immutable
class WorkbenchState {
  const WorkbenchState({
    required this.sidebarWidth,
    required this.sidebarCollapsed,
    required this.bottomPanelHeight,
    required this.bottomPanelCollapsed,
    this.editorInspectorWidth = _defaultEditorInspectorWidth,
    this.monitorInspectorWidth,
    this.location,
  });

  factory WorkbenchState.defaults() => const WorkbenchState(
    sidebarWidth: _defaultSidebarWidth,
    sidebarCollapsed: false,
    bottomPanelHeight: _defaultBottomPanelHeight,
    // The bottom panel surfaces secondary, less-frequently-needed content
    // (task-08 owns its exact contents); collapsed is the least surprising
    // first-launch state.
    bottomPanelCollapsed: true,
    editorInspectorWidth: _defaultEditorInspectorWidth,
  );

  /// REQ-UI-136: the page or destination last shown, which a relaunch restores;
  /// null when nothing was recorded. The tab state an older build saved under
  /// other keys is not read.
  final WorkbenchLocation? location;

  final double sidebarWidth;
  final bool sidebarCollapsed;
  final double bottomPanelHeight;
  final bool bottomPanelCollapsed;

  /// REQ-UI-084 task-04 (AC-004): the editor screen's resizable inspector
  /// panel width. Owned and persisted by `PipelineEditorScreen`, not by
  /// `WorkbenchShell` -- see the field group's doc comment above.
  final double editorInspectorWidth;

  /// REQ-UI-125 AC-003: the run monitor's node inspector width. Null means
  /// the user never resized it, which the monitor turns into one third of
  /// its body width on first open rather than a fixed pixel default. Owned
  /// and persisted by the monitor's cockpit body, like [editorInspectorWidth].
  final double? monitorInspectorWidth;

  WorkbenchState copyWith({
    double? sidebarWidth,
    bool? sidebarCollapsed,
    double? bottomPanelHeight,
    bool? bottomPanelCollapsed,
    double? editorInspectorWidth,
    double? monitorInspectorWidth,
    WorkbenchLocation? location,
  }) {
    return WorkbenchState(
      location: location ?? this.location,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
      bottomPanelHeight: bottomPanelHeight ?? this.bottomPanelHeight,
      bottomPanelCollapsed: bottomPanelCollapsed ?? this.bottomPanelCollapsed,
      editorInspectorWidth: editorInspectorWidth ?? this.editorInspectorWidth,
      monitorInspectorWidth: monitorInspectorWidth ?? this.monitorInspectorWidth,
    );
  }

  factory WorkbenchState.fromMap(Map<String, dynamic> map) {
    return WorkbenchState(
      location: WorkbenchLocation.fromMap(map['location']),
      sidebarWidth: _parseDouble(map['sidebarWidth']) ?? _defaultSidebarWidth,
      sidebarCollapsed: map['sidebarCollapsed'] is bool
          ? map['sidebarCollapsed'] as bool
          : false,
      bottomPanelHeight:
          _parseDouble(map['bottomPanelHeight']) ?? _defaultBottomPanelHeight,
      bottomPanelCollapsed: map['bottomPanelCollapsed'] is bool
          ? map['bottomPanelCollapsed'] as bool
          : true,
      editorInspectorWidth:
          _parseDouble(map['editorInspectorWidth']) ??
          _defaultEditorInspectorWidth,
      monitorInspectorWidth: _parseDouble(map['monitorInspectorWidth']),
    );
  }

  static double? _parseDouble(Object? raw) =>
      raw is num ? raw.toDouble() : null;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'location': location?.toMap(),
    'sidebarWidth': sidebarWidth,
    'sidebarCollapsed': sidebarCollapsed,
    'bottomPanelHeight': bottomPanelHeight,
    'bottomPanelCollapsed': bottomPanelCollapsed,
    'editorInspectorWidth': editorInspectorWidth,
    'monitorInspectorWidth': monitorInspectorWidth,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkbenchState &&
          location == other.location &&
          sidebarWidth == other.sidebarWidth &&
          sidebarCollapsed == other.sidebarCollapsed &&
          bottomPanelHeight == other.bottomPanelHeight &&
          bottomPanelCollapsed == other.bottomPanelCollapsed &&
          editorInspectorWidth == other.editorInspectorWidth &&
          monitorInspectorWidth == other.monitorInspectorWidth;

  @override
  int get hashCode => Object.hash(
    location,
    sidebarWidth,
    sidebarCollapsed,
    bottomPanelHeight,
    bottomPanelCollapsed,
    editorInspectorWidth,
    monitorInspectorWidth,
  );
}

class WorkbenchPreferences {
  WorkbenchPreferences({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _keyPrefix = 'workbench/';

  String _key(String projectId) => '$_keyPrefix$projectId';

  Future<WorkbenchState> load(String projectId) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_key(projectId));
    if (raw == null || raw.isEmpty) return WorkbenchState.defaults();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return WorkbenchState.defaults();
      }
      return WorkbenchState.fromMap(decoded);
    } catch (_) {
      return WorkbenchState.defaults();
    }
  }

  Future<void> save(String projectId, WorkbenchState state) async {
    final prefs = await _prefs;
    await prefs.setString(_key(projectId), jsonEncode(state.toMap()));
  }

  // Tail of the in-flight [update] chain; see [update].
  Future<void> _updateQueue = Future<void>.value();

  /// Atomic read-modify-write of [projectId]'s blob: [change] receives the
  /// freshest on-disk state and returns the state to save. Updates through
  /// this instance run one at a time. A bare `load` then `save` from two
  /// writers interleaves -- both read the old blob, and the later save
  /// discards the earlier one's field (REQ-UI-099 bug-007: a node selection
  /// lost to the bottom panel's auto-expand landing in the same frame).
  Future<void> update(
    String projectId,
    WorkbenchState Function(WorkbenchState onDisk) change,
  ) {
    final next = _updateQueue.then((_) async {
      final onDisk = await load(projectId);
      await save(projectId, change(onDisk));
    });
    _updateQueue = next.catchError((Object _) {});
    return next;
  }

  /// REQ-UI-087 AC-001: whether [projectId] has ever had a state blob
  /// written for it. This is the signal `WorkbenchShell` uses to tell "the
  /// user has never touched this project's sidebar/bottom-panel geometry"
  /// apart from "the geometry was explicitly restored to its default
  /// value" -- deliberately reusing the presence of the on-disk record
  /// itself rather than adding a new persisted field to [WorkbenchState]
  /// for the same purpose.
  Future<bool> hasSavedState(String projectId) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_key(projectId));
    return raw != null && raw.isNotEmpty;
  }
}
