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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_driver/driver_extension.dart';

/// Which app variant this entrypoint runs, set at build time with
/// `--dart-define=MCP_TARGET=demo|server`.
///
/// `demo` (the default) is the offline variant backed by in-memory fakes, so an
/// unattended verification run is hermetic — no server, no OAuth, no network.
/// `server` is the explicit opt-in that talks to a real Artalized server, and
/// is the variant to use whenever the behaviour under verification depends on
/// the server wire payload shape (a fake whose shape has drifted passes green
/// while the real app fails).
const String _target = String.fromEnvironment(
  'MCP_TARGET',
  defaultValue: 'demo',
);

/// Explicit server URL for the `server` target, set at build time with
/// `--dart-define=MCP_SERVER_URL=<url>`. Empty (the default) leaves the
/// existing `discoverServerUrl() ?? defaultServerUrl` resolution in
/// `buildServerApp()` unchanged. Unused by the `demo` target.
const String _serverUrl = String.fromEnvironment('MCP_SERVER_URL');

/// Driver-enabled entrypoint for MCP-driven runtime verification.
///
/// Identical to the app `lib/main_demo.dart` (or `lib/main.dart`, under
/// `MCP_TARGET=server`) runs, except that it registers the Flutter driver
/// extension before `runApp`. That extension is what makes the Dart MCP
/// server's `flutter_driver_command` tool usable against the live app: without
/// it every driver command fails with "The flutter driver extension is not
/// enabled".
///
/// It lives in `test_driver/` rather than `lib/` on purpose — `flutter_driver`
/// is a dev dependency, and files under `lib/` may only import regular
/// dependencies. Nothing driver-related is therefore reachable from a release
/// build.
///
/// This is the repository's only driver-enabled entrypoint: both app variants
/// are reached through the `MCP_TARGET` define above rather than through a
/// second hand-rolled `runApp` call that would drift from `buildServerApp()` /
/// `buildDemoApp()`.
///
/// Launched by `tools/mcp/app_launcher.py`; see `doc/test.md` for the workflow.
void main() async {
  enableFlutterDriverExtension();
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    _target == 'server'
        ? await buildServerApp(
            serverUrl: _serverUrl.isEmpty ? null : _serverUrl,
          )
        : buildDemoApp(),
  );
}
