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

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class PersistedSession {
  const PersistedSession({required this.sessionToken, required this.userId});

  final String sessionToken;
  final String userId;
}

abstract class SecureSessionStore {
  Future<PersistedSession?> read();
  Future<void> write(PersistedSession session);
  Future<void> clear();
}

class FlutterSecureSessionStore implements SecureSessionStore {
  FlutterSecureSessionStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _sessionTokenKey = 'artalized.session_token';
  static const _userIdKey = 'artalized.user_id';

  final FlutterSecureStorage _storage;

  @override
  Future<PersistedSession?> read() async {
    final token = await _storage.read(key: _sessionTokenKey);
    final userId = await _storage.read(key: _userIdKey);
    if (token == null || userId == null) {
      return null;
    }
    return PersistedSession(sessionToken: token, userId: userId);
  }

  @override
  Future<void> write(PersistedSession session) async {
    await _storage.write(key: _sessionTokenKey, value: session.sessionToken);
    await _storage.write(key: _userIdKey, value: session.userId);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _sessionTokenKey);
    await _storage.delete(key: _userIdKey);
  }
}

typedef SecureSessionStoreFactory = SecureSessionStore Function(
  String sessionKey,
);

/// Session store scoped to one saved endpoint at one address
/// (`ServerEndpoint.sessionKey`), so tokens never cross servers.
class EndpointSecureSessionStore implements SecureSessionStore {
  EndpointSecureSessionStore({
    required this.sessionKey,
    FlutterSecureStorage? storage,
  }) : _storage = storage ?? const FlutterSecureStorage();

  static const _sessionTokenKeyPrefix = 'artalized.session_token';
  static const _userIdKeyPrefix = 'artalized.user_id';

  final String sessionKey;
  final FlutterSecureStorage _storage;

  String get _tokenKey => '$_sessionTokenKeyPrefix.$sessionKey';
  String get _userKey => '$_userIdKeyPrefix.$sessionKey';

  @override
  Future<PersistedSession?> read() async {
    final token = await _storage.read(key: _tokenKey);
    final userId = await _storage.read(key: _userKey);
    if (token == null || userId == null) {
      return null;
    }
    return PersistedSession(sessionToken: token, userId: userId);
  }

  @override
  Future<void> write(PersistedSession session) async {
    await _storage.write(key: _tokenKey, value: session.sessionToken);
    await _storage.write(key: _userKey, value: session.userId);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _tokenKey);
    await _storage.delete(key: _userKey);
  }
}

/// Moves a pre-endpoints session (fixed keys) to [sessionKey]'s keys.
/// Idempotent; returns false instead of throwing when the keyring fails.
Future<bool> migrateLegacySession(
  FlutterSecureStorage storage,
  String sessionKey,
) async {
  try {
    final token = await storage.read(key: 'artalized.session_token');
    final userId = await storage.read(key: 'artalized.user_id');
    if (token != null && userId != null) {
      await EndpointSecureSessionStore(sessionKey: sessionKey, storage: storage)
          .write(PersistedSession(sessionToken: token, userId: userId));
      await storage.delete(key: 'artalized.session_token');
      await storage.delete(key: 'artalized.user_id');
    }
    return true;
  } catch (_) {
    return false;
  }
}
