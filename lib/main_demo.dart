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

import 'package:flutter/material.dart';

import 'src/demo/demo_app.dart';
import 'src/demo/demo_services.dart' show DemoAuthClient;

/// Offline demo entrypoint. Runs the Artalized UI against in-memory fake
/// services (no server, no real OAuth) so the demo walkthrough — including the
/// REQ-UI-034 unified launcher form — is fully exercisable with:
///
/// ```sh
/// cd ui && flutter run -d linux -t lib/main_demo.dart
/// ```
///
/// The default entrypoint (`lib/main.dart`) talks to a real server; this one
/// is the server-free demo build (REQ-UI-034 AC-008).
///
/// This entrypoint registers no Flutter driver extension, so real keyboard
/// input reaches every text field. Agent-driven runs use the driver-enabled
/// `test_driver/mcp_app.dart` instead (see `doc/test.md`).
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(buildDemoApp(signInDelay: DemoAuthClient.visibleSignInDelay));
}
