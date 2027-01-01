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

import 'auth_client.dart';

/// Resolves the shared anonymous session that a no-auth server binds.
///
/// On a no-auth server sign-in is optional: it accepts a `resume` that carries
/// no session token and answers with its single shared anonymous session.
/// Asking the server is what keeps the auth mode a server-owned fact — the
/// client never asserts a mode it has not observed, so a client pointed at an
/// authenticating server always falls through to the real sign-in flow.
abstract class AnonymousSessionClient {
  /// The anonymous session when the server runs in no-auth mode, or null when
  /// the server requires a real sign-in. Throws when the server gave no usable
  /// answer, so that its mode is still unknown.
  Future<AuthResult?> resolve();
}
