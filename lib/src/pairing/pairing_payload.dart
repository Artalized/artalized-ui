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

import '../config/server_url_validation.dart';

/// Builds the QR payload for [serverUrl]: `scheme://host[:port][path]` only.
///
/// Userinfo, query and fragment are dropped so the payload can never carry a
/// credential, token or session (address only). Throws [ArgumentError] when
/// [serverUrl] fails the shared server-URL rule.
String pairingPayloadFor(String serverUrl) {
  if (serverUrlValidationError(serverUrl) != null) {
    throw ArgumentError.value(
      serverUrl,
      'serverUrl',
      serverUrlValidationMessage,
    );
  }
  final parsed = Uri.parse(serverUrl.trim());
  final address = Uri(
    scheme: parsed.scheme,
    host: parsed.host,
    port: parsed.hasPort ? parsed.port : null,
    path: parsed.path,
  ).toString();
  return address.endsWith('/')
      ? address.substring(0, address.length - 1)
      : address;
}
