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

import '../connection/connection_failure_simulator.dart';
import '../connection/live_connection.dart';
import 'demo_services.dart';

/// Demo-only affordance, wired only in `demo_app.dart`, that flips the
/// shared [DemoHttpClient] between its default "always healthy" response and
/// a simulated failure. Exposed as a command-palette action
/// (`command_palette_entries.dart`) so a demo walkthrough can drive
/// `ConnectionController` into `unreachable`/`disconnected` for the
/// connection-status banner (REQ-UI-095 demo step 4) without a real server.
class DemoConnectionSimulator implements ConnectionFailureSimulator {
  DemoConnectionSimulator(this._httpClient, {this.onFailureStarted});

  final DemoHttpClient _httpClient;

  /// Called when a simulated failure starts (REQ-UI-108: the demo's local
  /// server restarts on another port).
  final void Function()? onFailureStarted;

  @override
  bool get isSimulatingFailure => _httpClient.simulateFailure;

  @override
  void toggle() {
    _httpClient.simulateFailure = !_httpClient.simulateFailure;
    if (_httpClient.simulateFailure) {
      onFailureStarted?.call();
    }
    demoRunListConnection.add(
      _httpClient.simulateFailure
          ? LiveConnectionState.disconnected
          : LiveConnectionState.connected,
    );
  }
}
