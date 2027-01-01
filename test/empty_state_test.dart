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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EmptyState', () {
    testWidgets('renders title, message and icon', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.inbox,
              title: 'Nothing here',
              message: 'Add one to get started.',
            ),
          ),
        ),
      );

      expect(find.text('Nothing here'), findsOneWidget);
      expect(find.text('Add one to get started.'), findsOneWidget);
      expect(find.byIcon(Icons.inbox), findsOneWidget);
      expect(find.byKey(EmptyState.titleKey), findsOneWidget);
    });

    testWidgets('renders the action and fires onAction on tap', (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.inbox,
              title: 'Nothing here',
              message: 'Add one to get started.',
              actionLabel: 'Add one',
              onAction: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.byKey(EmptyState.actionKey), findsOneWidget);
      expect(find.text('Add one'), findsOneWidget);

      await tester.tap(find.byKey(EmptyState.actionKey));
      await tester.pump();

      expect(tapped, isTrue);
    });

    testWidgets('renders with no action when both optionals are omitted',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmptyState(
              icon: Icons.inbox,
              title: 'Nothing here',
              message: 'Add one to get started.',
            ),
          ),
        ),
      );

      expect(find.byKey(EmptyState.actionKey), findsNothing);
    });

    test('the paired assert trips when only one optional is given', () {
      expect(
        () => EmptyState(
          icon: Icons.inbox,
          title: 'Nothing here',
          message: 'Add one to get started.',
          actionLabel: 'Add one',
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
