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

import 'package:artalized_ui/src/copy/status_labels.dart';
import 'package:artalized_ui/src/shell/workbench_run_row.dart';
import 'package:artalized_ui/src/theme/app_tokens.dart';
import 'package:artalized_ui/src/theme/status_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget row, {double width = 400}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, child: row),
    ),
  ),
);

WorkbenchRunRow _row({
  String status = 'running',
  String pipelineName = 'build',
  int runNumber = 3,
  String runId = 'run-abcdef123456',
  String? detail,
  VoidCallback? onTap,
}) => WorkbenchRunRow(
  status: status,
  pipelineName: pipelineName,
  runNumber: runNumber,
  runId: runId,
  startedAt: '2026-04-27T00:00:00Z',
  onTap: onTap ?? () {},
  detail: detail,
);

void main() {
  group('WorkbenchRunRow', () {
    for (final status in const [
      'running',
      'hitl_needed',
      'completed',
      'failed',
      'cancelled',
    ]) {
      testWidgets('status $status renders label, icon and colour', (
        tester,
      ) async {
        await tester.pumpWidget(_host(_row(status: status)));

        final label = tester.widget<Text>(
          find.byKey(WorkbenchRunRow.statusKey('run-abcdef123456')),
        );
        expect(label.data, runStatusLabel(status));
        expect(label.data, isNot(status == 'hitl_needed' ? status : ''));

        final context = tester.element(find.byType(WorkbenchRunRow));
        final tokens = context.tokens;
        final icon = tester.widget<Icon>(find.byType(Icon));
        expect(icon.icon, tokens.status.iconForState(runStatusToState(status)));
        expect(icon.color, tokens.status.forRunStatus(status));
      });
    }

    testWidgets('shows #runNumber when known', (tester) async {
      await tester.pumpWidget(_host(_row(runNumber: 3)));
      final text = tester.widget<Text>(
        find.byKey(WorkbenchRunRow.runNumberKey('run-abcdef123456')),
      );
      expect(text.data, '#3');
    });

    testWidgets('falls back to short run id when runNumber is 0', (
      tester,
    ) async {
      await tester.pumpWidget(_host(_row(runNumber: 0)));
      final text = tester.widget<Text>(
        find.byKey(WorkbenchRunRow.runNumberKey('run-abcdef123456')),
      );
      expect(text.data, 'ef123456');
    });

    testWidgets('renders detail when given', (tester) async {
      await tester.pumpWidget(_host(_row(detail: 'review node')));
      expect(find.text('review node'), findsOneWidget);
    });

    testWidgets('does not overflow at 200 px with a long name', (tester) async {
      await tester.pumpWidget(
        _host(
          _row(
            status: 'hitl_needed',
            pipelineName: 'a-very-long-pipeline-name-' * 6,
            detail: 'a-very-long-node-name-' * 6,
          ),
          width: 200,
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('onTap fires when the row is tapped', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(_row(onTap: () => taps++)));
      await tester.tap(find.byType(WorkbenchRunRow));
      expect(taps, 1);
    });
  });
}
