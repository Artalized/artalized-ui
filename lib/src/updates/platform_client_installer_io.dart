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

import 'android_updater.dart';
import 'client_installer.dart';
import 'linux_updater.dart';

/// The installer for this platform, or null when it has none.
ClientInstaller? createPlatformClientInstaller() => switch (Platform
    .operatingSystem) {
  'linux' => LinuxUpdater(),
  'android' => AndroidUpdater(),
  _ => null,
};
