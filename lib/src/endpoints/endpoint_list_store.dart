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

import 'package:shared_preferences/shared_preferences.dart';

import 'server_endpoint.dart';

/// Persisted shape of the saved endpoint list. Addresses only, never tokens.
class EndpointListSnapshot {
  const EndpointListSnapshot({required this.activeId, required this.endpoints});

  factory EndpointListSnapshot.fromJson(Map<String, dynamic> json) {
    final raw = (json['endpoints'] as List<dynamic>? ?? <dynamic>[]);
    return EndpointListSnapshot(
      activeId: json['active_id'] as String?,
      endpoints: raw
          .map(
            (entry) => ServerEndpoint.fromJson(entry as Map<String, dynamic>),
          )
          .toList(),
    );
  }

  final String? activeId;
  final List<ServerEndpoint> endpoints;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'active_id': activeId,
    'endpoints': endpoints.map((e) => e.toJson()).toList(),
  };
}

abstract class EndpointListStore {
  Future<EndpointListSnapshot?> load();
  Future<void> save(EndpointListSnapshot snapshot);
}

class SharedPreferencesEndpointListStore implements EndpointListStore {
  static const String storageKey = 'artalized.endpoints.v1';

  @override
  Future<EndpointListSnapshot?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(storageKey);
    if (raw == null) {
      return null;
    }
    try {
      return EndpointListSnapshot.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(EndpointListSnapshot snapshot) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(storageKey, jsonEncode(snapshot.toJson()));
  }
}

class InMemoryEndpointListStore implements EndpointListStore {
  String? _stored;

  @override
  Future<EndpointListSnapshot?> load() async {
    final raw = _stored;
    return raw == null
        ? null
        : EndpointListSnapshot.fromJson(
            jsonDecode(raw) as Map<String, dynamic>,
          );
  }

  @override
  Future<void> save(EndpointListSnapshot snapshot) async {
    _stored = jsonEncode(snapshot.toJson());
  }
}
