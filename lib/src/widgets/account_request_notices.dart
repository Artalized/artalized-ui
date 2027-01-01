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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/account_request.dart';
import '../people/account_requests_controller.dart';
import '../screens/people_screen.dart';
import '../theme/app_tokens.dart';

/// Tells the owner of the server, on any page, when somebody without access
/// tried to sign in for the first time.
class AccountRequestNotices extends StatefulWidget {
  const AccountRequestNotices({super.key, required this.child});

  static const reviewKey = Key('account-request-review');

  final Widget child;

  @override
  State<AccountRequestNotices> createState() => _AccountRequestNoticesState();
}

class _AccountRequestNoticesState extends State<AccountRequestNotices> {
  static const _duration = Duration(seconds: 12);

  late final AccountRequestsController _requests;
  late final StreamSubscription<AccountRequest> _arrivals;

  @override
  void initState() {
    super.initState();
    _requests = context.read<AccountRequestsController>();
    _arrivals = _requests.arrivals.listen(_show);
  }

  @override
  void dispose() {
    unawaited(_arrivals.cancel());
    super.dispose();
  }

  void _show(AccountRequest request) {
    if (_requests.isReviewing) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${request.email} wants to sign in to this server'),
        duration: _duration,
        persist: false,
        showCloseIcon: true,
        closeIconColor: context.tokens.colors.textMuted,
        action: SnackBarAction(
          key: AccountRequestNotices.reviewKey,
          label: 'Review',
          onPressed: _review,
        ),
      ),
    );
  }

  void _review() {
    // Another notice may have been waiting behind the one that opened the page.
    if (!mounted || _requests.isReviewing) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PeopleScreen()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
