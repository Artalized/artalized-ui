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

// REQ-SERVER-044: the owner sees who may sign in and who is connected, and adds,
// removes and signs out people.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration_test/helpers/fake_auth_client.dart';

class _FakePeople implements PeopleApiService {
  _FakePeople(this.people);

  ServerPeople people;
  PeopleApiException? listError;
  PeopleApiException? changeError;
  int listCount = 0;
  Future<void> Function()? onList;
  final List<String> changes = [];

  @override
  Future<ServerPeople> list() async {
    listCount++;
    await onList?.call();
    final error = listError;
    if (error != null) throw error;
    return people;
  }

  Future<void> _change(String change) async {
    final error = changeError;
    if (error != null) throw error;
    changes.add(change);
  }

  @override
  Future<void> add(String email) => _change('add $email');

  @override
  Future<void> remove(String email) => _change('remove $email');

  @override
  Future<void> signOut(String email) => _change('sign out $email');

  @override
  Future<void> ignoreRequest(String email) => _change('ignore $email');
}

const _owner = ServerAccount(
  access: AccountAccess.owner,
  email: 'owner@example.com',
  signIns: 1,
  connections: 2,
  remoteConnections: 1,
);
const _colleague = ServerAccount(
  access: AccountAccess.allowed,
  email: 'colleague@example.com',
  signIns: 1,
  connections: 1,
  remoteConnections: 1,
);
const _newcomer = ServerAccount(
  access: AccountAccess.allowed,
  email: 'newcomer@example.com',
);
const _former = ServerAccount(
  access: AccountAccess.removed,
  email: 'former@example.com',
);
const _programs = ServerAccount(access: AccountAccess.local, connections: 1);

ServerPeople _people({bool remoteAccess = true}) => ServerPeople(
  remoteAccess: remoteAccess,
  accounts: const [_owner, _colleague, _newcomer, _programs, _former],
);

const _request = AccountRequest(
  email: 'visitor@example.com',
  lastRequestedAt: '2026-12-31T10:00:00Z',
  attempts: 3,
);

Finder _inRow(String? email, String text) => find.descendant(
  of: find.byKey(PeopleScreen.rowKey(email)),
  matching: find.text(text),
);

void main() {
  late _FakePeople api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _FakePeople(_people());
  });

  Future<void> pump(
    WidgetTester tester, {
    Widget home = const PeopleScreen(),
  }) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(
            create: (_) => AuthController(FakeAuthClient()),
          ),
          ChangeNotifierProvider(
            create: (_) => ServerConfig(initialUrl: 'http://localhost:8765'),
          ),
          ChangeNotifierProvider(create: (_) => ThemeModeController()),
          Provider<PeopleApiServiceFactory>.value(value: () => api),
        ],
        child: MaterialApp(home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String email, Key action) async {
    await tester.tap(find.byKey(PeopleScreen.menuKey(email)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(action));
    await tester.pumpAndSettle();
  }

  testWidgets('shows who may sign in and who is connected', (tester) async {
    await pump(tester);

    expect(_inRow(_owner.email, 'Owner'), findsOneWidget);
    expect(_inRow(_owner.email, '2 connections, 1 remote'), findsOneWidget);
    expect(_inRow(_colleague.email, 'Connected now'), findsOneWidget);
    expect(_inRow(_colleague.email, '1 connection, remote'), findsOneWidget);
    expect(_inRow(_newcomer.email, 'Not signed in'), findsOneWidget);
    expect(_inRow(_former.email, 'Removed'), findsOneWidget);
    expect(
      _inRow(null, "1 connection, on the server's computer"),
      findsOneWidget,
    );
    expect(find.byKey(PeopleScreen.remoteAccessOffKey), findsNothing);
  });

  testWidgets('says so when remote access is off', (tester) async {
    api.people = _people(remoteAccess: false);
    await pump(tester);

    expect(find.byKey(PeopleScreen.remoteAccessOffKey), findsOneWidget);
  });

  testWidgets('adds a person and reads the list again', (tester) async {
    await pump(tester);
    final before = api.listCount;

    await tester.tap(find.byKey(PeopleScreen.addKey));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(PeopleScreen.emailFieldKey),
      ' new@example.com ',
    );
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();

    expect(api.changes, ['add new@example.com']);
    expect(api.listCount, before + 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('new@example.com can sign in now'), findsOneWidget);
  });

  testWidgets('asks for an address before it asks the server', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(PeopleScreen.addKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(PeopleScreen.emailFieldKey), 'robin');
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();

    expect(api.changes, isEmpty);
    expect(find.byKey(PeopleScreen.dialogErrorKey), findsOneWidget);
  });

  testWidgets('keeps the dialog open when the server refuses', (tester) async {
    api.changeError = PeopleApiException('That is an add-on.');
    await pump(tester);
    await tester.tap(find.byKey(PeopleScreen.addKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(PeopleScreen.emailFieldKey), 'a@b.c');
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('That is an add-on.'), findsOneWidget);
  });

  testWidgets('removes only after a confirmation', (tester) async {
    await pump(tester);
    await choose(tester, _colleague.email!, PeopleScreen.removeKey);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.changes, isEmpty);

    await choose(tester, _colleague.email!, PeopleScreen.removeKey);
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();
    expect(api.changes, ['remove colleague@example.com']);
  });

  testWidgets('signs a person out', (tester) async {
    await pump(tester);
    await choose(tester, _colleague.email!, PeopleScreen.signOutKey);
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();

    expect(api.changes, ['sign out colleague@example.com']);
  });

  testWidgets('goes back to the first page when the owner is signed out', (
    tester,
  ) async {
    await pump(tester, home: const Scaffold(body: Text('First page')));
    final context = tester.element(find.text('First page'));
    final auth = context.read<AuthController>();
    await auth.login();
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PeopleScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Reading the list again after the change is what ends the session here.
    api.onList = auth.logout;
    await choose(tester, _owner.email!, PeopleScreen.signOutKey);
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();

    expect(api.changes, ['sign out owner@example.com']);
    expect(find.byType(PeopleScreen), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('First page'), findsOneWidget);
  });

  testWidgets('offers only what is possible', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(PeopleScreen.menuKey(_owner.email!)));
    await tester.pumpAndSettle();
    expect(find.byKey(PeopleScreen.signOutKey), findsOneWidget);
    expect(find.byKey(PeopleScreen.removeKey), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(PeopleScreen.menuKey(_newcomer.email!)));
    await tester.pumpAndSettle();
    expect(find.byKey(PeopleScreen.signOutKey), findsNothing);
    expect(find.byKey(PeopleScreen.removeKey), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(PeopleScreen.allowKey));
    await tester.pumpAndSettle();
    expect(api.changes, ['add former@example.com']);
  });

  testWidgets('allows or ignores who wants to sign in', (tester) async {
    await pump(tester);
    expect(find.text('Wants to sign in'), findsNothing);

    api.people = const ServerPeople(
      remoteAccess: true,
      accounts: [_owner],
      requests: [_request],
    );
    await tester.tap(find.byKey(PeopleScreen.refreshKey));
    await tester.pumpAndSettle();
    expect(find.text('Wants to sign in'), findsOneWidget);
    expect(find.text('3 attempts, last'), findsOneWidget);

    // Letting somebody in is confirmed; nothing happens before.
    await tester.tap(find.byKey(PeopleScreen.allowRequestKey));
    await tester.pumpAndSettle();
    expect(api.changes, isEmpty);
    await tester.tap(find.byKey(PeopleScreen.confirmKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PeopleScreen.ignoreRequestKey));
    await tester.pumpAndSettle();
    expect(api.changes, [
      'add visitor@example.com',
      'ignore visitor@example.com',
    ]);
  });

  testWidgets('a refused address can be corrected right away', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(PeopleScreen.addKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(PeopleScreen.emailFieldKey), 'nobody');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.byKey(PeopleScreen.dialogErrorKey), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(PeopleScreen.emailFieldKey),
    );
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('follows people who come and go', (tester) async {
    await pump(tester);
    api.people = const ServerPeople(remoteAccess: true, accounts: [_owner]);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.byKey(PeopleScreen.rowKey(_colleague.email)), findsNothing);

    api.listError = PeopleApiException('The server cannot be reached');
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('The server cannot be reached'), findsOneWidget);
    expect(find.byKey(PeopleScreen.rowKey(_owner.email)), findsOneWidget);
  });

  testWidgets('fits a phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    api.people = const ServerPeople(
      remoteAccess: true,
      accounts: [_owner],
      requests: [_request],
    );
    await pump(tester);
    await tester.scrollUntilVisible(find.byKey(PeopleScreen.addKey), 100);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PeopleScreen.addKey));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings opens the page for the owner', (tester) async {
    await pump(tester, home: const SettingsScreen());
    final tile = find.byKey(SettingsScreen.peopleKey);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.byType(PeopleScreen), findsOneWidget);
  });

  testWidgets('Settings hides the page when the server refuses', (
    tester,
  ) async {
    api.listError = PeopleApiException('No.', code: 'not_authorized');
    await pump(tester, home: const SettingsScreen());

    expect(find.byKey(SettingsScreen.peopleKey), findsNothing);
  });
}
