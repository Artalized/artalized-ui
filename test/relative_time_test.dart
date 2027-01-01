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
  group('formatRelativeTime bucket boundaries', () {
    final now = DateTime(2026, 1, 1, 12, 0, 0);

    test('59s ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(seconds: 59)), now: now),
        '59s ago',
      );
    });

    test('60s -> 1m ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(seconds: 60)), now: now),
        '1m ago',
      );
    });

    test('59m ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(minutes: 59)), now: now),
        '59m ago',
      );
    });

    test('60m -> 1h ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(minutes: 60)), now: now),
        '1h ago',
      );
    });

    test('23h ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(hours: 23)), now: now),
        '23h ago',
      );
    });

    test('24h -> 1d ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(hours: 24)), now: now),
        '1d ago',
      );
    });

    test('7d ago (boundary, still bucketed)', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(days: 7)), now: now),
        '7d ago',
      );
    });

    test('7 days + 1 minute -> local date fallback', () {
      final instant = now.subtract(const Duration(days: 7, minutes: 1));
      final local = instant.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final expected = '${local.year}-${two(local.month)}-${two(local.day)}';
      expect(formatRelativeTime(instant, now: now), expected);
    });

    test('129d -> local date, not "129d ago"', () {
      final instant = now.subtract(const Duration(days: 129));
      final local = instant.toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final expected = '${local.year}-${two(local.month)}-${two(local.day)}';
      expect(formatRelativeTime(instant, now: now), expected);
    });

    test('future instant (clock skew) renders "just now"', () {
      expect(
        formatRelativeTime(now.add(const Duration(seconds: 5)), now: now),
        'just now',
      );
    });
  });

  group('formatRelativeTimeIso', () {
    test('unparseable input returns null', () {
      expect(formatRelativeTimeIso('not-a-date'), isNull);
    });

    test('parseable input returns a relative string', () {
      final iso = DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String();
      expect(formatRelativeTimeIso(iso), '5m ago');
    });
  });

  group('RelativeTimestamp widget', () {
    testWidgets('renders relative text and a tooltip with the ISO value',
        (tester) async {
      final iso = DateTime.now().subtract(const Duration(minutes: 3)).toIso8601String();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RelativeTimestamp(iso)),
        ),
      );

      expect(find.text('3m ago'), findsOneWidget);
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip));
      expect(tooltip.message, contains(iso));
    });

    testWidgets('falls back to the raw string with no tooltip when unparseable',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: RelativeTimestamp('garbage')),
        ),
      );

      expect(find.text('garbage'), findsOneWidget);
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('refreshes its label after refreshInterval without a parent rebuild',
        (tester) async {
      var current = DateTime(2026, 1, 1, 12, 0, 0);
      final iso = current.subtract(const Duration(seconds: 10)).toIso8601String();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RelativeTimestamp(iso, clock: () => current),
          ),
        ),
      );

      expect(find.text('10s ago'), findsOneWidget);

      current = current.add(const Duration(seconds: 40));
      await tester.pump(RelativeTimestamp.refreshInterval);

      expect(find.text('50s ago'), findsOneWidget);
      expect(find.text('10s ago'), findsNothing);
    });

    testWidgets('cancels its timer on dispose', (tester) async {
      final iso = DateTime.now().subtract(const Duration(seconds: 10)).toIso8601String();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RelativeTimestamp(iso)),
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SizedBox()),
        ),
      );

      // If the widget's Timer were still pending, flutter_test would fail
      // this test at teardown with a "pending timer" assertion.
    });
  });
}
