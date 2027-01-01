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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The name of the client's licence, as shown on the About screen.
const String clientLicenceName = 'Apache License 2.0';

/// The bundled licence text: the repository's own `LICENSE` file.
const String _clientLicenceAsset = 'LICENSE';

bool _registered = false;

/// Registers the client's own licence with Flutter's built-in
/// [LicenseRegistry] so it appears on the in-app licence page
/// (`showLicensePage`) alongside every open-source dependency licence.
///
/// Idempotent -- safe to call from every place that builds [ArtalizedApp]
/// (the real client, the demo variant, and every test that pumps the
/// widget directly) without registering the same entry more than once in
/// a single process.
void registerClientLicense() {
  if (_registered) {
    return;
  }
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      ['artalized_ui'],
      await rootBundle.loadString(_clientLicenceAsset),
    );
  });
}
