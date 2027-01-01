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

import 'account_request.dart';

/// What the owner of a server decided about an account.
enum AccountAccess {
  /// Owns the server; always lets itself in.
  owner,

  /// May sign in.
  allowed,

  /// Got in on the server's own computer, without being on a list.
  local,

  /// The owner removed it.
  removed;

  static AccountAccess fromWire(String value) => switch (value) {
    'owner' => AccountAccess.owner,
    'allowed' => AccountAccess.allowed,
    'removed' => AccountAccess.removed,
    _ => AccountAccess.local,
  };
}

/// One account in the server's `accounts` reply.
class ServerAccount {
  const ServerAccount({
    required this.access,
    this.email,
    this.signIns = 0,
    this.lastSignedInAt,
    this.connections = 0,
    this.remoteConnections = 0,
    this.connectedSince,
  });

  factory ServerAccount.fromJson(Map<String, dynamic> json) => ServerAccount(
    access: AccountAccess.fromWire(json['access'] as String),
    email: json['email'] as String?,
    signIns: json['sign_ins'] as int? ?? 0,
    lastSignedInAt: json['last_signed_in_at'] as String?,
    connections: json['connections'] as int? ?? 0,
    remoteConnections: json['remote_connections'] as int? ?? 0,
    connectedSince: json['connected_since'] as String?,
  );

  final AccountAccess access;

  /// Null for programs that got in on the server's computer without an
  /// account, and for an owner the server has not seen sign in yet.
  final String? email;

  /// How many saved sign-ins the account has.
  final int signIns;
  final String? lastSignedInAt;
  final int connections;
  final int remoteConnections;
  final String? connectedSince;

  bool get isConnected => connections > 0;
}

/// Everything the People page shows about a server.
class ServerPeople {
  const ServerPeople({
    required this.accounts,
    required this.remoteAccess,
    this.requests = const [],
  });

  factory ServerPeople.fromJson(Map<String, dynamic> json) => ServerPeople(
    accounts: [
      for (final account in json['accounts'] as List<dynamic>)
        ServerAccount.fromJson(account as Map<String, dynamic>),
    ],
    remoteAccess: json['remote_access'] as bool? ?? false,
    requests: AccountRequest.listFromJson(json),
  );

  final List<ServerAccount> accounts;

  /// Who tried to sign in without access, the newest first.
  final List<AccountRequest> requests;

  /// Whether the server was started for connections from elsewhere.
  final bool remoteAccess;
}
