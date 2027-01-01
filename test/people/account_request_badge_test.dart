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


// REQ-SERVER-045: Settings carries the number of people who want to sign in, in
// both layouts, until the owner has decided.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../integration_test/helpers/pump_helpers.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(WidgetTester tester, Size size, Key settled) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(buildDemoApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LoginScreen.loginButtonKey));
    await pumpUntil(
      tester,
      () => find.byKey(settled).evaluate().isNotEmpty,
      description: 'the workbench',
    );
    await tester.pumpAndSettle();
  }

  bool shows(WidgetTester tester, Key badge) =>
      tester.widget<Badge>(find.byKey(badge)).isLabelVisible;

  Future<void> ignoreRequest(WidgetTester tester) async {
    final people = find.byKey(SettingsScreen.peopleKey);
    expect(find.text('1 request to sign in'), findsOneWidget);
    await tester.ensureVisible(people);
    await tester.pumpAndSettle();
    await tester.tap(people);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PeopleScreen.ignoreRequestKey));
    await tester.pumpAndSettle();
    expect(find.text('Wants to sign in'), findsNothing);
  }

  testWidgets('on the rail', (tester) async {
    const badge = WorkbenchRail.settingsBadgeKey;
    await open(tester, const Size(1440, 900), badge);
    expect(shows(tester, badge), isTrue);

    await tester.tap(find.byKey(WorkbenchRail.settingsKey));
    await tester.pumpAndSettle();
    await ignoreRequest(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(shows(tester, badge), isFalse);
  });

  testWidgets('in the menu of a phone', (tester) async {
    const badge = CompactShell.overflowBadgeKey;
    await open(tester, const Size(400, 850), badge);
    expect(shows(tester, badge), isTrue);

    await tester.tap(find.byKey(CompactShell.overflowMenuKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings (1)'));
    await tester.pumpAndSettle();
    await ignoreRequest(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(shows(tester, badge), isFalse);

    // The demo's own services finish their last delayed answers.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
