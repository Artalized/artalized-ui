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

import '../models/server_account.dart';

/// Thrown when the server refuses a request about its accounts, or does not
/// answer it. [message] is the reason to show.
class PeopleApiException implements Exception {
  PeopleApiException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'PeopleApiException: $message';
}

typedef PeopleApiServiceFactory = PeopleApiService Function();

/// Who may sign in to the server. Every call is for its owner only.
abstract class PeopleApiService {
  Future<ServerPeople> list();

  /// Lets the Google account [email] sign in from now on.
  Future<void> add(String email);

  /// Refuses [email] from now on and disconnects it.
  Future<void> remove(String email);

  /// Ends every sign-in of [email], which may sign in again.
  Future<void> signOut(String email);

  /// Takes the request of [email] off the list. It stays refused.
  Future<void> ignoreRequest(String email);
}
