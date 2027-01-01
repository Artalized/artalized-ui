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

import '../auth/auth_controller.dart';
import '../models/account_request.dart';
import 'account_request_feed.dart';

/// The requests that wait for the owner, for the number at Settings and for
/// one notice per address. Follows the sign-in: another one starts anew.
class AccountRequestsController extends ChangeNotifier {
  AccountRequestsController({
    required AuthController auth,
    required AccountRequestFeedFactory feedFactory,
  }) : _auth = auth,
       _feedFactory = feedFactory {
    _auth.addListener(_followSignIn);
    _followSignIn();
  }

  final AuthController _auth;
  final AccountRequestFeedFactory _feedFactory;
  final _arrivals = StreamController<AccountRequest>.broadcast();
  String? _token;
  AccountRequestFeed? _feed;

  /// The addresses this client has seen, or null before the first list.
  Set<String>? _seen;

  /// Whether the People page is open, which shows the requests itself.
  bool isReviewing = false;

  List<AccountRequest> _waiting = const [];
  List<AccountRequest> get waiting => _waiting;

  /// Requests of addresses that were not known yet. Those that waited already
  /// at the sign-in are in the number only.
  Stream<AccountRequest> get arrivals => _arrivals.stream;

  void _followSignIn() {
    if (_auth.token == _token) return;
    _token = _auth.token;
    _feed?.dispose();
    _feed = null;
    _seen = null;
    if (_waiting.isNotEmpty) {
      _waiting = const [];
      notifyListeners();
    }
    if (_token != null) {
      final feed = _feedFactory();
      _feed = feed;
      feed.requests.listen((requests) {
        if (identical(feed, _feed)) _onRequests(requests);
      });
      feed.start();
    }
  }

  void _onRequests(List<AccountRequest> requests) {
    final seen = _seen;
    _waiting = requests;
    _seen = {...?seen, for (final request in requests) request.email};
    notifyListeners();
    if (seen != null) {
      requests
          .where((request) => !seen.contains(request.email))
          .forEach(_arrivals.add);
    }
  }

  @override
  void dispose() {
    _auth.removeListener(_followSignIn);
    _feed?.dispose();
    _feed = null;
    unawaited(_arrivals.close());
    super.dispose();
  }
}
