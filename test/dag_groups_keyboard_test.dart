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
// REQ-UI-131: groups, skipped markers and the show-skipped control by keyboard
// and screen reader, and what selecting a hidden node shows.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/grouped_run_monitor.dart';
import 'support/req_ui_096_fakes.dart';

final _setup = find.byKey(DagGroupWidget.groupKey('setup'));
final _marker = find.byKey(DagSkippedMarkerWidget.markerKey('probe'));
final _control = find.byKey(ShowSkippedControl.controlKey);
Finder _card(String nodeId) => find.byKey(DagNodeWidget.nodeKey(nodeId));

const _drawnKeys = ['dag-node-', 'dag-group-', 'dag-skipped-', 'dag-show-'];

// The key of the drawn item that holds the focus.
String? _focusedKey() {
  String? found;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((element) {
    if (element.widget.key case ValueKey<String>(
      :final value,
    ) when _drawnKeys.any(value.startsWith)) {
      found = value;
    }
    return found == null;
  });
  return found;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

// Presses Tab until the item with [key] holds the focus.
Future<void> _tabTo(WidgetTester tester, String key) async {
  for (var step = 0; step < 40 && _focusedKey() != key; step++) {
    await _press(tester, LogicalKeyboardKey.tab);
  }
  expect(_focusedKey(), key);
}

void _expectCentered(WidgetTester tester, Finder item) {
  final offset = tester.getCenter(item) - canvasViewportCenter(tester);
  expect(offset.distance, lessThan(2));
}

void main() {
  testWidgets('Tab visits groups, markers and nodes in canvas order, then the '
      'show-skipped control', (tester) async {
    await pumpRunMonitor(tester, groupedRun);

    await _tabTo(tester, 'dag-group-setup');
    final visited = [_focusedKey()];
    for (var step = 0; step < 6; step++) {
      await _press(tester, LogicalKeyboardKey.tab);
      visited.add(_focusedKey());
    }

    expect(visited, [
      'dag-group-setup',
      'dag-skipped-probe',
      'dag-group-delivery',
      'dag-node-build',
      'dag-group-checks',
      'dag-node-review',
      'dag-show-skipped',
    ]);
  });

  testWidgets('labels carry the name, status and counts', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpRunMonitor(tester, groupedRun);

    expect(
      find.bySemanticsLabel('setup, Group, Succeeded, 2 succeeded'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'delivery, Group, Running, 1 waiting for you, 1 succeeded',
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('2 nodes skipped'), findsOneWidget);
    expect(
      tester.getSemantics(_control),
      isSemantics(
        label: 'Show skipped nodes',
        value: '2 skipped',
        isButton: true,
        hasToggledState: true,
        isToggled: false,
      ),
    );
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('setup, Group, Succeeded, 2 succeeded'),
      ),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
    );
    semantics.dispose();
  });

  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('${key.keyLabel} opens and closes a group and keeps the focus '
        'on it', (tester) async {
      await pumpRunMonitor(tester, groupedRun);
      await _tabTo(tester, 'dag-group-setup');

      await _press(tester, key);
      expect(_card('install'), findsOneWidget);
      expect(_focusedKey(), 'dag-group-setup');

      await _press(tester, key);
      expect(_card('install'), findsNothing);
      expect(_focusedKey(), 'dag-group-setup');
    });

    testWidgets('${key.keyLabel} shows and folds the skipped nodes', (
      tester,
    ) async {
      await pumpRunMonitor(tester, groupedRun);
      await _tabTo(tester, 'dag-show-skipped');

      await _press(tester, key);
      expect(_card('probe'), findsOneWidget);
      expect(_marker, findsNothing);
      expect(_focusedKey(), 'dag-show-skipped');

      await _press(tester, key);
      expect(_card('probe'), findsNothing);
      expect(_marker, findsOneWidget);
    });
  }

  testWidgets('selecting a node, or requesting its answer, opens its groups '
      'and centers it', (tester) async {
    final (controller, _) = await pumpRunMonitor(tester, groupedRun);
    controller
      ..toggleGroup('checks')
      ..toggleGroup('delivery');
    await tester.pumpAndSettle();
    expect(_card('review'), findsNothing);

    controller.selectNode('review');
    await tester.pumpAndSettle();
    expect(tester.widget<DagNodeWidget>(_card('review')).isSelected, isTrue);
    _expectCentered(tester, _card('review'));

    controller
      ..toggleGroup('delivery')
      ..clearNodeSelection();
    await tester.pumpAndSettle();
    expect(_card('build'), findsNothing);

    controller.requestAnswer('build');
    await tester.pumpAndSettle();
    _expectCentered(tester, _card('build'));
  });

  testWidgets('tapping a visible node does not move the canvas', (
    tester,
  ) async {
    await pumpRunMonitor(tester, groupedRun);
    await tester.tap(_setup);
    await tester.pumpAndSettle();
    final transform = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    final before = transform.value.clone();

    await tester.tap(_card('install'));
    await tester.pumpAndSettle();

    expect(tester.widget<DagNodeWidget>(_card('install')).isSelected, isTrue);
    expect(transform.value, before);
  });

  testWidgets('a monitor opened on a folded node selects and centers its '
      'marker and leaves the setting', (tester) async {
    final semantics = tester.ensureSemantics();
    final flags = FeatureFlags();
    await pumpRunMonitor(
      tester,
      groupedRun,
      flags: flags,
      initialNodeId: 'repair',
    );

    expect(
      tester.getSemantics(find.bySemanticsLabel('2 nodes skipped')),
      isSemantics(isSelected: true),
    );
    _expectCentered(tester, _marker);
    expect(flags.showSkippedNodes, isFalse);
    expect(_card('repair'), findsNothing);
    semantics.dispose();
  });
}
