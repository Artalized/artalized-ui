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
import 'dart:ui';

import 'package:flutter/material.dart';

import 'src/server_app.dart';
import 'src/updates/client_start_report.dart';

/// Runs startup inside a guarded zone with a `PlatformDispatcher` error
/// handler as a second layer, so that any exception escaping before the
/// first frame paints can never take down the whole process.
///
/// `web_socket_anonymous_session_client.dart`'s `resolve()` and
/// `auth_controller.dart`'s `bootstrap()` already guard their own fallible
/// calls with try/catch on the documented contract that "the login screen
/// stands" no matter what the startup probe does. This is the process-level
/// safety net for the one call site that turns out not to be watertight
/// (REQ-UI-073 bug-002/arch-001): an error that still escapes here is
/// logged instead of reaching the Dart VM's default unhandled-exception
/// handler, which would otherwise terminate the process before any window
/// is ever shown. `runZonedGuarded` catches errors on async chains started
/// within its callback (covering `initState`'s fire-and-forget
/// `bootstrap()` call); `PlatformDispatcher.instance.onError` additionally
/// catches framework-level errors the zone does not see.
void main() {
  runZonedGuarded<void>(
    () async {
      final binding = WidgetsFlutterBinding.ensureInitialized();
      PlatformDispatcher.instance.onError = (error, stack) {
        _reportStartupError(error, stack);
        return true;
      };
      runApp(await buildServerApp());
      await binding.waitUntilFirstFrameRasterized;
      reportClientStart();
    },
    _reportStartupError,
  );
}

void _reportStartupError(Object error, StackTrace stack) {
  // No crash-reporting service is wired up yet (out of scope for
  // REQ-UI-073); logging to stderr is strictly better than the previous
  // behavior of silently terminating the whole process with zero windows
  // and zero diagnostics.
  // ignore: avoid_print
  print('Unhandled startup error (app continues running): $error\n$stack');
}
