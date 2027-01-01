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

import 'client_manifest_source.dart';
import 'client_release.dart';

enum ClientCheckState { ok, disabled, unavailable }

/// The client half of a check.
class ClientUpdateStatus {
  const ClientUpdateStatus.ok(ClientRelease this.release, {required this.isNewer})
    : state = ClientCheckState.ok,
      problem = null;

  const ClientUpdateStatus.disabled()
    : state = ClientCheckState.disabled,
      release = null,
      isNewer = false,
      problem = null;

  /// [problem] is null when the running version itself is unknown.
  const ClientUpdateStatus.unavailable([this.problem])
    : state = ClientCheckState.unavailable,
      release = null,
      isNewer = false;

  final ClientCheckState state;

  /// The newest published release; null unless [state] is ok.
  final ClientRelease? release;

  /// Whether [release] is newer than the running client.
  final bool isNewer;
  final ClientManifestProblem? problem;
}
