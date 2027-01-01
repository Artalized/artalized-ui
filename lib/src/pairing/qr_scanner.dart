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

import 'package:flutter/widgets.dart';

/// Injectable QR scanning abstraction (camera hidden behind an interface so
/// integration tests and the demo build can supply fakes).
///
/// Implementations must not validate the payload: it is untrusted input and
/// the caller validates it with the shared server-URL rule.
abstract class QrScanner {
  /// Whether this platform can scan (a usable camera is available).
  bool get isSupported;

  /// Returns the raw decoded payload, or null when the user cancels.
  Future<String?> scan(BuildContext context);
}

/// Default for tests and platforms without a camera.
class UnsupportedQrScanner implements QrScanner {
  const UnsupportedQrScanner();

  @override
  bool get isSupported => false;

  @override
  Future<String?> scan(BuildContext context) async => null;
}
