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

/// Tells the Linux launcher that this version works, in the file the launcher
/// names; without the report it goes back to the previous version. Does
/// nothing when no launcher waits for one.
void reportClientStart([Map<String, String>? environment]) {
  final path =
      (environment ?? Platform.environment)['ARTALIZED_UI_START_REPORT'];
  if (path == null || path.isEmpty) {
    return;
  }
  try {
    File(path).writeAsStringSync('');
  } on FileSystemException {
    // The launcher stopped waiting and removed its directory.
  }
}
