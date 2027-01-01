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

// REQ-UI-087 AC-001 (unit half): the shared breakpoint source classifies a
// width into exactly one of the three width classes, with the lower edge of
// each band inclusive, and `BuildContext.widthClass` tracks the window size
// reported by `MediaQuery.sizeOf`. The no-overflow sweep at 360/768/1440 px
// is the integration half, covered by the widget-test sweep (Task 06) --
// this file only asserts the classification building block that mechanism
// is built from.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppBreakpoints.classify', () {
    const cases = <(double, AppWidthClass)>[
      (359, AppWidthClass.compact),
      (360, AppWidthClass.compact),
      (599, AppWidthClass.compact),
      (600, AppWidthClass.medium),
      (1023, AppWidthClass.medium),
      (1024, AppWidthClass.expanded),
      (1440, AppWidthClass.expanded),
    ];

    for (final (width, expected) in cases) {
      test('$width px classifies as $expected', () {
        expect(AppBreakpoints.classify(width), expected);
      });
    }
  });

  group('BuildContext.widthClass', () {
    testWidgets('follows the current window size', (tester) async {
      addTearDown(tester.view.reset);

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(capturedContext.widthClass, AppWidthClass.expanded);
      expect(capturedContext.isExpanded, isTrue);
      expect(capturedContext.isCompact, isFalse);

      tester.view.physicalSize = const Size(360, 800);
      await tester.pump();

      expect(capturedContext.widthClass, AppWidthClass.compact);
      expect(capturedContext.isCompact, isTrue);
      expect(capturedContext.isExpanded, isFalse);
    });
  });
}
