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

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/public_api_version.dart';

enum EndpointReachability { reachable, unreachable }

class EndpointProbeResult {
  const EndpointProbeResult({
    required this.reachability,
    required this.checkedAt,
    this.publicApiVersion,
    this.publicApiMajor,
    this.serverVersion,
  });

  final EndpointReachability reachability;
  final String? publicApiVersion;
  final int? publicApiMajor;

  /// Null until the server's discovery document carries `server_version`.
  final String? serverVersion;
  final DateTime checkedAt;

  bool get reachable => reachability == EndpointReachability.reachable;
  bool get compatible => reachable && publicApiMajor == kClientPublicApiMajor;
}

/// Unauthenticated probe over the public discovery document (`GET /api`).
class EndpointProbe {
  EndpointProbe({
    http.Client? client,
    this.timeout = const Duration(seconds: 2),
    DateTime Function()? clock,
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  final http.Client _client;
  final Duration timeout;
  final DateTime Function() _clock;

  Future<EndpointProbeResult> probe(String url) async {
    try {
      final response =
          await _client.get(Uri.parse('$url/api')).timeout(timeout);
      return _fromResponse(response);
    } catch (_) {
      return _unreachable();
    }
  }

  EndpointProbeResult _fromResponse(http.Response response) {
    if (response.statusCode != 200) {
      return _unreachable();
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic> || decoded['service'] != 'artalized') {
      return _unreachable();
    }
    final major = decoded['public_api_major'];
    final version = decoded['public_api_version'];
    final serverVersion = decoded['server_version'];
    return EndpointProbeResult(
      reachability: EndpointReachability.reachable,
      checkedAt: _clock(),
      publicApiMajor: major is int ? major : null,
      publicApiVersion: version is String ? version : null,
      serverVersion: serverVersion is String ? serverVersion : null,
    );
  }

  EndpointProbeResult _unreachable() => EndpointProbeResult(
        reachability: EndpointReachability.unreachable,
        checkedAt: _clock(),
      );
}
