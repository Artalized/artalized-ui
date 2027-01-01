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
  group('ErrorNotice', () {
    testWidgets('renders the message and invokes onRetry when tapped',
        (tester) async {
      var retried = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorNotice(
              message: 'Failed to load projects.',
              onRetry: () => retried = true,
            ),
          ),
        ),
      );

      expect(find.text('Failed to load projects.'), findsOneWidget);
      await tester.tap(find.byKey(ErrorNotice.retryKey));
      await tester.pump();
      expect(retried, isTrue);
    });

    testWidgets('omits Details when no details are supplied', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorNotice(
              message: 'Failed to load projects.',
              onRetry: () {},
            ),
          ),
        ),
      );

      expect(find.byKey(ErrorNotice.detailsKey), findsNothing);
    });

    testWidgets(
        'keeps the raw exception out of the tree until Details is tapped',
        (tester) async {
      final exception = Exception('boom: connection refused');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorNotice(
              message: 'Failed to load projects.',
              onRetry: () {},
              details: exception,
            ),
          ),
        ),
      );

      expect(find.byKey(ErrorNotice.detailsTextKey), findsNothing);
      expect(find.textContaining('connection refused'), findsNothing);

      await tester.tap(find.byKey(ErrorNotice.detailsKey));
      await tester.pump();

      expect(find.byKey(ErrorNotice.detailsTextKey), findsOneWidget);
      expect(find.textContaining('connection refused'), findsOneWidget);
    });
  });
}
