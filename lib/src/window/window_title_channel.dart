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

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// The first-party channel native desktop runners implement `setTitle` on.
///
/// See `ui/linux/runner/my_application.cc`, `ui/windows/runner/flutter_window.cpp`
/// and `ui/macos/Runner/MainFlutterWindow.swift` for the native handlers.
const MethodChannel _windowChannel = MethodChannel('artalized/window');

/// Applies [title] as the platform-visible window/tab title.
///
/// Desktop hosts (Linux, Windows, macOS) receive it over the
/// `artalized/window` MethodChannel. Web and mobile hosts have no
/// window-title concept, so [title] instead drives the OS-level app
/// switcher / browser tab description via
/// [SystemChrome.setApplicationSwitcherDescription].
///
/// A [MissingPluginException] — raised whenever the host has not registered
/// a handler, notably the integration-test harness — is swallowed rather
/// than rethrown so this call never crashes a host that has not implemented
/// the channel.
Future<void> setPlatformWindowTitle(String title) async {
  final isDesktop =
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);
  try {
    if (isDesktop) {
      await _windowChannel.invokeMethod<void>('setTitle', title);
      return;
    }
    await SystemChrome.setApplicationSwitcherDescription(
      ApplicationSwitcherDescription(label: title, primaryColor: 0xFF000000),
    );
  } on MissingPluginException {
    // No host implementation available (e.g. integration-test harness) --
    // the title simply does not change on that host.
  }
}
