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

// REQ-SERVER-045: the owner hears of people who try to sign in without access.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../integration_test/helpers/fake_auth_client.dart';
import '../support/fake_web_socket_channel.dart';

class _FakeFeed implements AccountRequestFeed {
  final _requests = StreamController<List<AccountRequest>>.broadcast();
  bool isDisposed = false;

  void send(List<String> emails) => _requests.add([
    for (final email in emails)
      AccountRequest(email: email, lastRequestedAt: '2026-12-31T10:00:00Z'),
  ]);

  @override
  Stream<List<AccountRequest>> get requests => _requests.stream;

  @override
  void start() {}

  @override
  void dispose() => isDisposed = true;
}

class _FakePeople implements PeopleApiService {
  @override
  Future<ServerPeople> list() async =>
      const ServerPeople(accounts: [], remoteAccess: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _row(String email) => {
  'email': email,
  'first_requested_at': '2026-12-31T10:00:00Z',
  'last_requested_at': '2026-12-31T10:00:00Z',
  'attempts': 1,
};

void main() {
  group('the feed', () {
    late FakeRunServer server;
    late WebSocketAccountRequestFeed feed;
    late List<List<String>> received;

    setUp(() {
      server = FakeRunServer();
      feed = WebSocketAccountRequestFeed(
        serverConfig: ServerConfig(initialUrl: 'http://server'),
        authController: signedInAuth(),
        connector: server.connector,
        reconnectDelay: server.delay,
      );
      received = [];
      feed.requests.listen(
        (requests) => received.add([for (final r in requests) r.email]),
      );
      addTearDown(feed.dispose);
    });

    test('sends the list, every change, and the list after a drop', () async {
      server.requests.add(_row('a@example.com'));
      feed.start();
      await pumpEventQueue();
      server.channels.single.push({
        'type': 'account_requests_changed',
        'requests': <Object>[],
      });
      await pumpEventQueue();
      server.requests.add(_row('b@example.com'));
      server.channels.single.drop();
      await pumpEventQueue();
      await server.elapse();

      expect(received, [
        ['a@example.com'],
        <String>[],
        ['a@example.com', 'b@example.com'],
      ]);
    });

    test('keeps trying a server that is not there yet', () async {
      server.down = true;
      feed.start();
      await pumpEventQueue();
      server.down = false;
      await server.elapse();
      expect(received, [<String>[]]);
    });

    test('does not ask again when the server refuses', () async {
      server.ownsServer = false;
      feed.start();
      await pumpEventQueue();
      expect(server.channels, hasLength(1));
      expect(server.delays, isEmpty);
      expect(received, isEmpty);
    });
  });

  test('every sign-in has a feed of its own', () async {
    final auth = AuthController(FakeAuthClient());
    final feeds = <_FakeFeed>[];
    final controller = AccountRequestsController(
      auth: auth,
      feedFactory: () {
        feeds.add(_FakeFeed());
        return feeds.last;
      },
    );
    expect(feeds, isEmpty);
    await auth.login();
    feeds.single.send(['a@example.com']);
    await pumpEventQueue();
    expect(controller.waiting, hasLength(1));
    await auth.logout();
    expect(controller.waiting, isEmpty);
    expect(feeds.single.isDisposed, isTrue);
    await auth.login();
    expect(feeds, hasLength(2));
    controller.dispose();
    expect(feeds.last.isDisposed, isTrue);
  });

  testWidgets('one notice per new address leads to the People page', (
    tester,
  ) async {
    final auth = AuthController(FakeAuthClient());
    await auth.login();
    final feed = _FakeFeed();
    final controller = AccountRequestsController(
      auth: auth,
      feedFactory: () => feed,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: controller),
          Provider<PeopleApiServiceFactory>.value(value: _FakePeople.new),
        ],
        child: const MaterialApp(
          home: AccountRequestNotices(child: Scaffold()),
        ),
      ),
    );

    feed.send(['old@example.com']);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    feed.send(['new@example.com', 'old@example.com']);
    await tester.pumpAndSettle();
    expect(
      find.text('new@example.com wants to sign in to this server'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    // The same address again, and one that was ignored meanwhile.
    feed.send([]);
    feed.send(['new@example.com']);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);

    feed.send(['third@example.com']);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(AccountRequestNotices.reviewKey));
    await tester.pumpAndSettle();
    expect(find.byType(PeopleScreen), findsOneWidget);

    // The open page shows it already.
    feed.send(['fourth@example.com']);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
