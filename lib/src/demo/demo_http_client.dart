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

import 'package:http/http.dart' as http;

// Responds with HTTP 200 {"status":"ok"} so ConnectionController reports
// "connected" without a real server running -- unless [simulateFailure] is
// set, in which case every request fails with 503 so the demo build can
// drive ConnectionController into `unreachable`/`disconnected` (see
// DemoConnectionSimulator, wired only in demo_app.dart).
class DemoHttpClient extends http.BaseClient {
  static final _healthBody = utf8.encode('{"status":"ok"}');

  bool simulateFailure = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (simulateFailure) {
      return http.StreamedResponse(const Stream.empty(), 503);
    }
    return http.StreamedResponse(
      Stream.value(_healthBody),
      200,
      headers: const {'content-type': 'application/json'},
    );
  }
}
