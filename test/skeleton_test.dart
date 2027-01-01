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
  group('SkeletonList', () {
    testWidgets('renders rowCount rows with list/row keys and no spinner',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SkeletonList(rowCount: 4, animate: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(SkeletonList.listKey), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(SkeletonList.rowKey(i)), findsOneWidget);
      }
      expect(find.byType(SkeletonRow), findsNWidgets(4));
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('disposes its animation controller with no ticker error',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SkeletonList()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Remove the widget from the tree; disposing a still-repeating
      // controller without cancelling it would surface as a test failure
      // (a ticker still active after test ended).
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
