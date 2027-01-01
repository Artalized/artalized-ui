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

/// An account that Google confirmed, that may not sign in, and that tried to.
class AccountRequest {
  const AccountRequest({
    required this.email,
    required this.lastRequestedAt,
    this.attempts = 1,
  });

  factory AccountRequest.fromJson(Map<String, dynamic> json) => AccountRequest(
    email: json['email'] as String,
    lastRequestedAt: json['last_requested_at'] as String,
    attempts: json['attempts'] as int? ?? 1,
  );

  /// The `requests` of a server frame. A server from before requests were kept
  /// sends none.
  static List<AccountRequest> listFromJson(Map<String, dynamic> json) => [
    for (final request in json['requests'] as List<dynamic>? ?? const [])
      AccountRequest.fromJson(request as Map<String, dynamic>),
  ];

  final String email;
  final String lastRequestedAt;
  final int attempts;
}
