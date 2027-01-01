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

import 'package:artalized_ui/artalized_ui.dart';

/// In-memory `SecureSessionStore` for integration tests. Avoids touching the
/// real `flutter_secure_storage` (libsecret on Linux) so tests are hermetic.
///
/// Optional `readGate` lets a test hold the bootstrap read open indefinitely
/// so intermediate widget-tree state can be inspected; complete the gate to
/// let the read resolve. `readError` simulates a keychain failure so the
/// graceful-degrade path can be verified.
class FakeSecureSessionStore implements SecureSessionStore {
  FakeSecureSessionStore({
    PersistedSession? initial,
    this.readGate,
    this.readError,
  }) : _session = initial;

  PersistedSession? _session;
  final Completer<void>? readGate;
  final Object? readError;

  int readCount = 0;
  int writeCount = 0;
  int clearCount = 0;

  PersistedSession? get current => _session;

  @override
  Future<PersistedSession?> read() async {
    readCount++;
    if (readGate != null) {
      await readGate!.future;
    }
    if (readError != null) {
      throw readError!;
    }
    return _session;
  }

  @override
  Future<void> write(PersistedSession session) async {
    writeCount++;
    _session = session;
  }

  @override
  Future<void> clear() async {
    clearCount++;
    _session = null;
  }
}

/// Per-endpoint in-memory stores, so tests can assert each server's contents.
class FakeEndpointSessionStores {
  final Map<String, FakeSecureSessionStore> stores =
      <String, FakeSecureSessionStore>{};

  FakeSecureSessionStore storeFor(String endpointId) =>
      stores.putIfAbsent(endpointId, FakeSecureSessionStore.new);

  SecureSessionStore factory(String endpointId) => storeFor(endpointId);
}
