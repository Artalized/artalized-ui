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
  group('TruncatedName', () {
    testWidgets('renders a long name with ellipsis overflow and a tooltip',
        (tester) async {
      const longName =
          'a-very-long-pipeline-name-that-does-not-fit-in-the-available-width';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 80,
              child: TruncatedName(longName, maxWidth: 80),
            ),
          ),
        ),
      );

      final textWidget = tester.widget<Text>(find.text(longName));
      expect(textWidget.overflow, TextOverflow.ellipsis);
      expect(textWidget.maxLines, 1);
      expect(textWidget.softWrap, false);

      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, longName);
    });

    testWidgets('omits the tooltip when showTooltip is false', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TruncatedName('short-name', showTooltip: false),
          ),
        ),
      );

      expect(find.byType(Tooltip), findsNothing);
    });
  });
}
