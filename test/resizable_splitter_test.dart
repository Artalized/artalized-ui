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

import 'package:artalized_ui/src/shell/resizable_splitter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _splitterKey = Key('splitter-under-test');

void main() {
  group('ResizableSplitter', () {
    testWidgets('horizontal drag reports the expected extent', (tester) async {
      final changes = <double>[];
      double? committed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: ResizableSplitter(
                key: _splitterKey,
                axis: Axis.horizontal,
                extent: 200,
                minExtent: 100,
                maxExtent: 400,
                onChanged: changes.add,
                onDragEnd: (value) => committed = value,
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byKey(_splitterKey), const Offset(30, 0));
      await tester.pumpAndSettle();

      expect(changes, isNotEmpty);
      expect(changes.last, closeTo(230, 0.5));
      expect(committed, closeTo(230, 0.5));
    });

    testWidgets('vertical drag reports the expected extent', (tester) async {
      final changes = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: ResizableSplitter(
                key: _splitterKey,
                axis: Axis.vertical,
                extent: 200,
                minExtent: 100,
                maxExtent: 400,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byKey(_splitterKey), const Offset(0, -40));
      await tester.pumpAndSettle();

      expect(changes.last, closeTo(160, 0.5));
    });

    testWidgets('clamps at the maximum extent', (tester) async {
      final changes = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: ResizableSplitter(
                key: _splitterKey,
                axis: Axis.horizontal,
                extent: 390,
                minExtent: 100,
                maxExtent: 400,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byKey(_splitterKey), const Offset(200, 0));
      await tester.pumpAndSettle();

      expect(changes.last, 400);
    });

    testWidgets('clamps at the minimum extent', (tester) async {
      final changes = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: ResizableSplitter(
                key: _splitterKey,
                axis: Axis.horizontal,
                extent: 110,
                minExtent: 100,
                maxExtent: 400,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byKey(_splitterKey), const Offset(-200, 0));
      await tester.pumpAndSettle();

      expect(changes.last, 100);
    });

    testWidgets('invert flips the drag direction', (tester) async {
      final changes = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: ResizableSplitter(
                key: _splitterKey,
                axis: Axis.vertical,
                extent: 200,
                minExtent: 100,
                maxExtent: 400,
                invert: true,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );

      // A downward drag (positive dy) shrinks the extent when inverted --
      // the bottom panel's top-edge splitter case.
      await tester.drag(find.byKey(_splitterKey), const Offset(0, 40));
      await tester.pumpAndSettle();

      expect(changes.last, closeTo(160, 0.5));
    });
  });
}
