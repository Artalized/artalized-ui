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

import 'dart:io';

/// Checks if the Artalized server is reachable at [url]/health.
///
/// Returns true when the server responds with HTTP 200 within [timeout].
/// Used by real-server e2e tests to skip gracefully when the server is not
/// running.
Future<bool> isServerReachable({
  String url = 'http://127.0.0.1:8765',
  Duration timeout = const Duration(seconds: 3),
}) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse('$url/health');
    final request = await client.getUrl(uri).timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return response.statusCode == 200;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
