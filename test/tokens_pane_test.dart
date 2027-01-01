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

import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_chart.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_data_table.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/token_swatch.dart';
import 'package:artalized_ui/src/screens/monitor/tokens/tokens_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-PIPELINE-090 AC-003 / AC-004 / AC-005 / AC-007 widget tests for the
// Tokens tab, driven by the demo service's wire-shaped ledger (four
// invocations: two models, one cold start, one miss, two hits).

class _BareService implements PipelineMonitorApiService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingService extends _BareService with MonitorTokenEconomicsSource {
  @override
  Future<RunUsageLedger> getRunUsageLedger(String runId) =>
      Future.error(PipelineMonitorApiException('boom'));

  @override
  Future<NodeInteractions> getNodeInteractions(
    String runId,
    String nodeId, {
    int? attempt,
  }) => Future.error(PipelineMonitorApiException('boom'));
}

Future<void> _pump(
  WidgetTester tester, {
  PipelineMonitorApiService? service,
  List<String>? exported,
  Size size = const Size(1200, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final demo = DemoPipelineMonitorApiService();
  addTearDown(demo.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TokensPane(
          service: service ?? demo,
          runId: 'demo-run-12345678',
          exportSink: (name, json) async => exported?.add(json),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, Key dropdown, String label) async {
  await tester.tap(find.byKey(dropdown));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

List<String> _barLabels(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(
      of: find.byKey(TokenChart.chartKey),
      matching: find.byType(Text),
    ),
  ))
    // Node, attempt and model only; the trailing total-input figure is
    // asserted by its own test.
    if (text.data != null && text.data!.contains(' · '))
      text.data!.split(' · ').take(2).join(' · '),
];

void main() {
  testWidgets('stat tiles total the ledger and name the miss share', (
    tester,
  ) async {
    await _pump(tester);

    String tileText(Key key) => tester
        .widgetList<Text>(
          find.descendant(of: find.byKey(key), matching: find.byType(Text)),
        )
        .map((t) => t.data)
        .join('|');

    // 12+640+11800 + 8+310+3200 + 9+420+640+11800 + 6+210+150+3200 = 32,405
    expect(tileText(TokensPane.runTokensTileKey), contains('32,405'));
    // read 15000 / (input 35 + write 15790 + read 15000)
    expect(tileText(TokensPane.hitRateTileKey), contains('49%'));
    // 3200 of 15790 cache-write tokens came from the one miss
    expect(tileText(TokensPane.cacheWriteTileKey), contains('15,790'));
    expect(tileText(TokensPane.cacheWriteTileKey), contains('20% from misses'));
    expect(tileText(TokensPane.missTileKey), contains('1'));
    expect(find.byKey(TokensPane.byModelKey), findsOneWidget);
    expect(find.textContaining('claude-sonnet-5  '), findsOneWidget);
  });

  testWidgets(
    'chart marks the miss with a MISS label and the cold start quietly',
    (tester) async {
      await _pump(tester);

      expect(find.byKey(TokenChart.barKey(0)), findsOneWidget);
      expect(find.byKey(TokenChart.barKey(3)), findsOneWidget);
      expect(find.byKey(MissLabel.chartKey), findsOneWidget);
      expect(find.byKey(ColdLabel.chartKey), findsOneWidget);
      // Only the miss bar carries the dashed outline painter.
      final dashed = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.byKey(TokenChart.chartKey),
              matching: find.byType(CustomPaint),
            ),
          )
          .where((p) => p.foregroundPainter is DashedOutlinePainter);
      expect(dashed, hasLength(1));
    },
  );

  testWidgets('legend swatches are the colours the chart draws', (
    tester,
  ) async {
    await _pump(tester);

    final chartColors = tester
        .widgetList<ColoredBox>(
          find.descendant(
            of: find.byKey(TokenChart.chartKey),
            matching: find.byType(ColoredBox),
          ),
        )
        .map((box) => box.color)
        .toSet();
    final legendColors = tester
        .widgetList<TokenSwatch>(
          find.descendant(
            of: find.byKey(TokenLegend.legendKey),
            matching: find.byType(TokenSwatch),
          ),
        )
        .map((swatch) => swatch.color)
        .toSet();

    expect(legendColors, containsAll(chartColors));
    // Two models x four token-kind shades.
    expect(legendColors, hasLength(8));
    expect(
      find.descendant(
        of: find.byKey(TokenLegend.legendKey),
        matching: find.text('claude-haiku-5'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(TokenLegend.legendKey),
        matching: find.byKey(MissLabel.chartKey),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(TokenLegend.legendKey),
        matching: find.text('MISS'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('bars scale with the available width, not fixed pixels', (
    tester,
  ) async {
    await _pump(tester, size: const Size(1200, 900));
    final wide = tester.getSize(find.byKey(TokenChart.barKey(0))).width;
    await _pump(tester, size: const Size(600, 900));
    final narrow = tester.getSize(find.byKey(TokenChart.barKey(0))).width;

    expect(narrow, lessThan(wide));
    // The pane's padding is constant, so the row width tracks the viewport
    // closely: halving the viewport roughly halves the row.
    expect(narrow / wide, closeTo(0.5, 0.06));
  });

  testWidgets('node and model filters narrow the chart, tiles and Data view', (
    tester,
  ) async {
    await _pump(tester);

    await _choose(tester, TokensPane.modelFilterKey, 'claude-haiku-5');
    expect(_barLabels(tester), hasLength(2));
    expect(
      _barLabels(tester).every((l) => l.contains('claude-haiku-5')),
      isTrue,
    );
    expect(find.byKey(TokenChart.barKey(2)), findsNothing);

    await _choose(tester, TokensPane.modelFilterKey, 'All models');
    await _choose(tester, TokensPane.nodeFilterKey, 'narrate');
    expect(_barLabels(tester), hasLength(2));
    expect(_barLabels(tester).every((l) => l.startsWith('narrate')), isTrue);

    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
    expect(find.byKey(TokenDataTable.tableKey), findsOneWidget);
    expect(find.byKey(TokenChart.chartKey), findsNothing);
    expect(find.text('concierge'), findsNothing);
  });

  testWidgets(
    'sort: group by model is stable, most tokens first, data stays in '
    'execution order',
    (tester) async {
      await _pump(tester);

      expect(_barLabels(tester), [
        'narrate #1 · claude-sonnet-5',
        'concierge #1 · claude-haiku-5',
        'narrate #2 · claude-sonnet-5',
        'concierge #2 · claude-haiku-5',
      ]);

      await _choose(tester, TokensPane.sortKey, 'Group by model');
      expect(_barLabels(tester), [
        'narrate #1 · claude-sonnet-5',
        'narrate #2 · claude-sonnet-5',
        'concierge #1 · claude-haiku-5',
        'concierge #2 · claude-haiku-5',
      ]);

      await _choose(tester, TokensPane.sortKey, 'Most tokens first');
      expect(_barLabels(tester), [
        'narrate #2 · claude-sonnet-5',
        'narrate #1 · claude-sonnet-5',
        'concierge #2 · claude-haiku-5',
        'concierge #1 · claude-haiku-5',
      ]);

      await tester.tap(find.text('Data'));
      await tester.pumpAndSettle();
      final cells = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(TokenDataTable.tableKey),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data)
          .where((d) => d == 'narrate' || d == 'concierge')
          .toList();
      expect(cells, ['narrate', 'concierge', 'narrate', 'concierge']);
    },
  );

  testWidgets('Data view token cells carry the chart swatch colours', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();

    final dataSwatches = tester
        .widgetList<TokenSwatch>(
          find.descendant(
            of: find.byKey(TokenDataTable.tableKey),
            matching: find.byType(TokenSwatch),
          ),
        )
        .map((s) => s.color)
        .toSet();
    expect(dataSwatches, hasLength(8));
    expect(find.text('MISS'), findsOneWidget);
  });

  testWidgets('each invocation shows its total input-side figure in the Data '
      'view and the chart', (tester) async {
    await _pump(tester);

    // narrate #1: input 12 + cache write 11,800 + cache read 0.
    expect(find.textContaining('11,812 in'), findsOneWidget);
    final tooltip = tester.widget<Tooltip>(
      find.descendant(
        of: find.byKey(TokenChart.barKey(0)),
        matching: find.byType(Tooltip),
      ),
    );
    expect(tooltip.message, startsWith('Total input 11,812 (input 12 + '));

    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
    expect(find.text('TOTAL INPUT'), findsOneWidget);
    // narrate #2: 9 + 640 + 11,800, with the four raw columns kept.
    final total = find.byKey(TokenDataTable.totalInputKey('narrate', 2));
    expect(tester.widget<Text>(total).data, '12,449');
    expect(find.text('INPUT'), findsOneWidget);
  });

  testWidgets(
    'Export JSON writes the filtered runs.usage message, token-only',
    (tester) async {
      final exported = <String>[];
      await _pump(tester, exported: exported);
      await _choose(tester, TokensPane.modelFilterKey, 'claude-haiku-5');

      await tester.tap(find.byKey(TokensPane.exportKey));
      await tester.pumpAndSettle();

      final message = jsonDecode(exported.single) as Map<String, dynamic>;
      expect(message['type'], 'run_usage');
      final invocations = message['invocations'] as List;
      expect(invocations, hasLength(2));
      expect(invocations.map((i) => i['cache_status']), ['miss', 'hit']);
      expect(exported.single, isNot(contains('cost')));
      expect(exported.single, isNot(contains('color')));
      expect(message['invocations'].first.keys.toSet(), {
        'node_id',
        'item_key',
        'attempt',
        'served_model',
        'input_tokens',
        'output_tokens',
        'cache_write_tokens',
        'cache_read_tokens',
        'cache_status',
      });
    },
  );

  testWidgets('a service without the capability shows an unavailable message', (
    tester,
  ) async {
    await _pump(tester, service: _BareService());
    expect(find.byKey(TokensPane.unavailableKey), findsOneWidget);
  });

  testWidgets('a failed fetch is contained in the tab with a retry', (
    tester,
  ) async {
    await _pump(tester, service: _FailingService());
    expect(find.byKey(TokensPane.errorKey), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
