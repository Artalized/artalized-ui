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

import '../models/account_request.dart';
import '../models/server_account.dart';
import '../people/account_request_feed.dart';
import '../people/people_api_service.dart';

/// An in-memory list of people, so that the People page works without a server.
class DemoPeopleApiService implements PeopleApiService {
  final Map<String, ServerAccount> _accounts = {
    'dana@example.com': ServerAccount(
      access: AccountAccess.owner,
      email: 'dana@example.com',
      signIns: 2,
      lastSignedInAt: _ago(const Duration(hours: 3)),
      connections: 2,
      remoteConnections: 1,
      connectedSince: _ago(const Duration(hours: 3)),
    ),
    'robin@example.com': ServerAccount(
      access: AccountAccess.allowed,
      email: 'robin@example.com',
      signIns: 1,
      lastSignedInAt: _ago(const Duration(minutes: 12)),
      connections: 1,
      remoteConnections: 1,
      connectedSince: _ago(const Duration(minutes: 12)),
    ),
    'sam@example.com': ServerAccount(
      access: AccountAccess.allowed,
      email: 'sam@example.com',
      signIns: 1,
      lastSignedInAt: _ago(const Duration(days: 2)),
    ),
    'former@example.com': const ServerAccount(
      access: AccountAccess.removed,
      email: 'former@example.com',
    ),
  };

  final List<AccountRequest> _requests = [
    AccountRequest(
      email: 'alex@example.com',
      lastRequestedAt: _ago(const Duration(minutes: 5)),
      attempts: 2,
    ),
  ];
  final _requestChanges = StreamController<void>.broadcast();

  static String _ago(Duration age) =>
      DateTime.now().toUtc().subtract(age).toIso8601String();

  @override
  Future<ServerPeople> list() async => ServerPeople(
    remoteAccess: true,
    requests: List.of(_requests),
    accounts: [
      for (final access in AccountAccess.values)
        ..._accounts.values.where((account) => account.access == access),
    ],
  );

  @override
  Future<void> add(String email) async => _set(email, AccountAccess.allowed);

  @override
  Future<void> remove(String email) async => _set(email, AccountAccess.removed);

  @override
  Future<void> signOut(String email) async => _set(
    email,
    _accounts[email.toLowerCase()]?.access ?? AccountAccess.allowed,
  );

  @override
  Future<void> ignoreRequest(String email) async => _endRequest(email);

  void _endRequest(String email) {
    _requests.removeWhere((request) => request.email == email);
    _requestChanges.add(null);
  }

  void _set(String email, AccountAccess access) {
    final address = email.trim().toLowerCase();
    _accounts[address] = ServerAccount(access: access, email: address);
    _endRequest(address);
  }
}

/// The requests of a [DemoPeopleApiService].
class DemoAccountRequestFeed implements AccountRequestFeed {
  DemoAccountRequestFeed(this._people);

  final DemoPeopleApiService _people;
  final _requests = StreamController<List<AccountRequest>>.broadcast();
  StreamSubscription<void>? _changes;

  @override
  Stream<List<AccountRequest>> get requests => _requests.stream;

  @override
  void start() {
    _changes = _people._requestChanges.stream.listen((_) => _send());
    _send();
  }

  void _send() => _requests.add(List.of(_people._requests));

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    unawaited(_requests.close());
  }
}
