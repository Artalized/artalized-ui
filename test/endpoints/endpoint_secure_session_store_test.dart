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

import 'package:artalized_ui/src/auth/secure_session_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const session = PersistedSession(sessionToken: 't', userId: 'u');

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('two endpoints are isolated; clear leaves the other', () async {
    final a = EndpointSecureSessionStore(sessionKey: 'a');
    final b = EndpointSecureSessionStore(sessionKey: 'b');
    await a.write(session);
    expect(await b.read(), isNull);
    await b.write(const PersistedSession(sessionToken: 'x', userId: 'y'));
    await a.clear();
    expect(await a.read(), isNull);
    expect((await b.read())?.sessionToken, 'x');
  });

  test('legacy migration moves and deletes, idempotently', () async {
    FlutterSecureStorage.setMockInitialValues({
      'artalized.session_token': 't',
      'artalized.user_id': 'u',
    });
    const storage = FlutterSecureStorage();
    expect(await migrateLegacySession(storage, 'e1'), isTrue);
    expect((await EndpointSecureSessionStore(sessionKey: 'e1').read())?.userId,
        'u');
    expect(await FlutterSecureSessionStore().read(), isNull);
    expect(await migrateLegacySession(storage, 'e1'), isTrue);
    expect((await EndpointSecureSessionStore(sessionKey: 'e1').read())?.userId,
        'u');
  });
}
