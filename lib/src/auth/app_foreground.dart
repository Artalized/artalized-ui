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
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Whether this platform cuts the network of an app that is in the background.
///
/// Android 15 and newer do so seconds after another app came in front, and
/// close the open connections. iOS suspends the app.
bool get losesNetworkInBackground =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Completes when the app is in front, or when [cancelled] completes.
Future<void> waitForForeground(Future<void> cancelled) async {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) return;
  final resumed = Completer<void>();
  final listener = AppLifecycleListener(
    onResume: () {
      if (!resumed.isCompleted) resumed.complete();
    },
  );
  try {
    await Future.any([resumed.future, cancelled]);
  } finally {
    listener.dispose();
  }
}
