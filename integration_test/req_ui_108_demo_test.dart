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

// Demo evidence for REQ-UI-108 AC-009/AC-010: the offline demo build ships
// three saved endpoints with distinct names and colours, and switching to
// another one swaps the data and the active-endpoint banner. AC-011 to
// AC-013: the laptop row is the managed live-local entry; a simulated server
// restart moves it to the next scripted address and source.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:artalized_ui/src/connection/connection_failure_simulator.dart';

import 'helpers/pump_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'TC-002 (demo): the demo lists three endpoints and switching to the '
    'team server swaps the projects and the banner -- AC-009/AC-010',
    (tester) async {
      await tester.pumpWidget(buildDemoApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchSidebar.switcherKey).evaluate().isNotEmpty,
        description: 'laptop workbench after demo login',
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('active-endpoint-banner-name')))
            .data,
        'Laptop (local)',
      );

      await tester.tap(find.byKey(EndpointChip.chipKey).first);
      await tester.pumpAndSettle();

      final endpoints = demoEndpoints();
      expect(endpoints.map((e) => e.colorValue).toSet(), hasLength(3));
      for (final endpoint in endpoints) {
        expect(find.byKey(endpointRowKey(endpoint.id)), findsOneWidget);
      }
      expect(find.text('Colleague (HTTP)'), findsOneWidget);
      expect(
        find.byKey(endpointRowIncompatibleKey(DemoActiveEndpoint.colleagueId)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(endpointRowKey(DemoActiveEndpoint.teamId)));
      await tester.pumpAndSettle();

      // A saved endpoint without a session lands on the login screen.
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchSidebar.switcherKey).evaluate().isNotEmpty,
        description: 'team workbench after demo login',
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('active-endpoint-banner-name')))
            .data,
        'Team server',
      );

      await tester.tap(find.byKey(WorkbenchSidebar.switcherKey));
      await tester.pumpAndSettle();
      expect(find.text('Team Billing'), findsWidgets);
      expect(find.text('Demo Sandbox'), findsNothing);
    },
  );

  testWidgets(
    'TC-012 to TC-014 (demo): the managed laptop row follows a restarted '
    'local server and names its source -- AC-011/AC-012/AC-013',
    (tester) async {
      await tester.pumpWidget(buildDemoApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(LoginScreen.loginButtonKey));
      await pumpUntil(
        tester,
        () => find.byKey(WorkbenchSidebar.switcherKey).evaluate().isNotEmpty,
        description: 'laptop workbench after demo login',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(EndpointChip.chipKey).first);
      await tester.pumpAndSettle();

      String sourceLine() => tester
          .widget<Text>(find.byKey(endpointRowSourceKey(DemoActiveEndpoint.laptopId)))
          .data!;
      final simulator = Provider.of<ConnectionFailureSimulator?>(
        tester.element(find.byKey(endpointSwitcherKey)),
        listen: false,
      )!;

      // Only the managed laptop row names a source; saved rows never do.
      expect(sourceLine(), contains('dev.json'));
      expect(
        find.byKey(endpointRowSourceKey(DemoActiveEndpoint.teamId)),
        findsNothing,
      );

      // The local server restarts: the registered service answers.
      simulator.toggle();
      await pumpUntil(
        tester,
        () => sourceLine().contains('registered service'),
        description: 'laptop row on the registered service',
        timeout: const Duration(seconds: 15),
      );
      expect(find.textContaining('localhost:8766'), findsWidgets);
      simulator.toggle();

      // And again: only the pinned address is left.
      simulator.toggle();
      await pumpUntil(
        tester,
        () => sourceLine().contains('config.toml [server] url'),
        description: 'laptop row on the pinned address',
        timeout: const Duration(seconds: 15),
      );
      expect(find.textContaining('localhost:8767'), findsWidgets);
      simulator.toggle();
      await tester.pumpAndSettle();
      expect(find.byKey(endpointRowKey(DemoActiveEndpoint.laptopId)), findsOneWidget);
    },
  );
}
