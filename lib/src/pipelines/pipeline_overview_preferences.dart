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

enum PipelineSortMode { manual, alphabetical }

@immutable
class PipelineOverviewState {
  const PipelineOverviewState({
    required this.sortMode,
    required this.manualOrder,
    required this.showNonInvocable,
  });

  factory PipelineOverviewState.defaults() => const PipelineOverviewState(
    sortMode: PipelineSortMode.manual,
    manualOrder: <String>[],
    showNonInvocable: false,
  );

  factory PipelineOverviewState.fromMap(Map<String, dynamic> map) {
    final modeRaw = map['sortMode'];
    final orderRaw = map['manualOrder'];
    return PipelineOverviewState(
      sortMode: _parseSortMode(modeRaw),
      manualOrder: orderRaw is List
          ? orderRaw.whereType<String>().toList(growable: false)
          : const <String>[],
      showNonInvocable: map['showNonInvocable'] is bool
          ? map['showNonInvocable'] as bool
          : false,
    );
  }

  static PipelineSortMode _parseSortMode(Object? raw) {
    if (raw is String) {
      for (final mode in PipelineSortMode.values) {
        if (mode.name == raw) return mode;
      }
    }
    return PipelineSortMode.manual;
  }

  final PipelineSortMode sortMode;
  final List<String> manualOrder;
  final bool showNonInvocable;

  PipelineOverviewState copyWith({
    PipelineSortMode? sortMode,
    List<String>? manualOrder,
    bool? showNonInvocable,
  }) {
    return PipelineOverviewState(
      sortMode: sortMode ?? this.sortMode,
      manualOrder: manualOrder ?? this.manualOrder,
      showNonInvocable: showNonInvocable ?? this.showNonInvocable,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
    'sortMode': sortMode.name,
    'manualOrder': manualOrder,
    'showNonInvocable': showNonInvocable,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PipelineOverviewState &&
          sortMode == other.sortMode &&
          listEquals(manualOrder, other.manualOrder) &&
          showNonInvocable == other.showNonInvocable;

  @override
  int get hashCode =>
      Object.hash(sortMode, Object.hashAll(manualOrder), showNonInvocable);
}

class PipelineOverviewPreferences {
  PipelineOverviewPreferences({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  final Future<SharedPreferences> _prefs;

  static const String _keyPrefix = 'pipeline_overview/';

  String _key(String projectId) => '$_keyPrefix$projectId';

  Future<PipelineOverviewState> load(String projectId) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_key(projectId));
    if (raw == null || raw.isEmpty) return PipelineOverviewState.defaults();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return PipelineOverviewState.defaults();
      }
      return PipelineOverviewState.fromMap(decoded);
    } catch (_) {
      return PipelineOverviewState.defaults();
    }
  }

  Future<void> save(String projectId, PipelineOverviewState state) async {
    final prefs = await _prefs;
    await prefs.setString(_key(projectId), jsonEncode(state.toMap()));
  }
}
