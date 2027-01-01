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

import 'package:flutter/foundation.dart';

import '../models/server_account.dart';
import 'people_api_service.dart';

/// The list behind the People page. It is read again after every change, and
/// regularly while the page is open, because people come and go.
class PeopleController extends ChangeNotifier {
  PeopleController(
    this._api, {
    Duration refreshInterval = const Duration(seconds: 15),
  }) {
    unawaited(refresh());
    _timer = Timer.periodic(refreshInterval, (_) => unawaited(refresh()));
  }

  final PeopleApiService _api;
  late final Timer _timer;
  bool _isDisposed = false;
  Future<void>? _refreshing;

  ServerPeople? _people;

  /// Null until the server has answered once.
  ServerPeople? get people => _people;

  String? _error;

  /// Why the list could not be read the last time.
  String? get error => _error;

  /// Joins a request that is already on its way.
  Future<void> refresh() => _refreshing ??= _read().whenComplete(() {
    _refreshing = null;
  });

  Future<void> _read() async {
    try {
      _people = await _api.list();
      _error = null;
    } on PeopleApiException catch (exception) {
      _error = exception.message;
    }
    if (!_isDisposed) notifyListeners();
  }

  /// The changes throw a [PeopleApiException] when the server refuses them.
  Future<void> add(String email) => _change(_api.add(email));

  Future<void> remove(String email) => _change(_api.remove(email));

  Future<void> signOut(String email) => _change(_api.signOut(email));

  Future<void> ignoreRequest(String email) => _change(_api.ignoreRequest(email));

  Future<void> _change(Future<void> change) async {
    await change;
    // A list requested before the change may not show it.
    await _refreshing;
    if (!_isDisposed) await refresh();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _timer.cancel();
    super.dispose();
  }
}
