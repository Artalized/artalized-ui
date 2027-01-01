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

// REQ-UI-093 task-03 (AC-002): widget coverage for the extracted
// `CompactRunCard` -- completed-of-total progress, an explicit Open run
// action, Pause shown-but-disabled with the shared capability tooltip, Stop
// wired to the existing confirm-then-cancel flow, and no overflow at 360px.

import 'package:artalized_ui/src/models/pipeline_run.dart';
import 'package:artalized_ui/src/monitor/pipeline_monitor_api_service.dart';
import 'package:artalized_ui/src/running/running_pipelines_api_service.dart';
import 'package:artalized_ui/src/shell/compact/compact_run_card.dart';
import 'package:artalized_ui/src/shell/compact/compact_runs_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';

const _run = PipelineRun(
  id: 'run-093-card',
  runNumber: 1,
  branch: 'main',
  status: 'running',
  startedAt: '2026-01-01T00:00:00Z',
);

RunningPipelineRow _row({int completed = 3, int? total = 7, String? status}) =>
    RunningPipelineRow(
      runId: _run.id,
      projectId: 'proj-093',
      projectName: 'Project 093',
      pipelineId: 'pipe-093',
      pipelineName: 'Card Pipeline',
      pipelineKnown: true,
      run: status == null
          ? _run
          : PipelineRun(
              id: _run.id,
              runNumber: _run.runNumber,
              branch: _run.branch,
              status: status,
              startedAt: _run.startedAt,
            ),
      currentNodeName: 'narrate',
      completedNodeCount: completed,
      totalNodeCount: total,
    );

Widget _harness(Widget child, {required FakePipelineMonitorApiService service}) {
  return MaterialApp(
    home: Provider<MonitorServiceFactory>.value(
      value: (projectId, pipelineId) => service,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets('shows completed-of-total node progress', (tester) async {
    final service = FakePipelineMonitorApiService();
    var opened = false;
    await tester.pumpWidget(
      _harness(
        CompactRunCard(row: _row(), onOpen: () => opened = true),
        service: service,
      ),
    );

    expect(find.text('3 of 7 nodes'), findsOneWidget);
    expect(opened, isFalse);
  });

  testWidgets('omits the progress line entirely when total node count is unknown', (tester) async {
    final service = FakePipelineMonitorApiService();
    await tester.pumpWidget(
      _harness(
        CompactRunCard(row: _row(total: null), onOpen: () {}),
        service: service,
      ),
    );

    expect(find.byKey(CompactRunsView.progressKey(_run.id)), findsNothing);
    expect(find.textContaining('null'), findsNothing);
  });

  testWidgets('omits the progress line entirely when total node count is zero', (tester) async {
    final service = FakePipelineMonitorApiService();
    await tester.pumpWidget(
      _harness(
        CompactRunCard(row: _row(total: 0), onOpen: () {}),
        service: service,
      ),
    );

    expect(find.byKey(CompactRunsView.progressKey(_run.id)), findsNothing);
  });

  testWidgets('Open run is enabled and invokes onOpen', (tester) async {
    final service = FakePipelineMonitorApiService();
    var opened = false;
    await tester.pumpWidget(
      _harness(
        CompactRunCard(row: _row(), onOpen: () => opened = true),
        service: service,
      ),
    );

    await tester.tap(find.byKey(CompactRunsView.openKey(_run.id)));
    await tester.pump();

    expect(opened, isTrue);
  });

  testWidgets('Pause is enabled on a running run and sends runs.pause', (
    tester,
  ) async {
    final service = FakePipelineMonitorApiService();
    await tester.pumpWidget(
      _harness(CompactRunCard(row: _row(), onOpen: () {}), service: service),
    );

    final pause = tester.widget<TextButton>(find.byKey(CompactRunsView.pauseKey(_run.id)));
    expect(pause.onPressed, isNotNull);


    await tester.tap(find.byKey(CompactRunsView.pauseKey(_run.id)));
    await tester.pumpAndSettle();

    expect(service.pausedRunIds, [_run.id]);
  });

  testWidgets('Resume shows in place of Pause on a paused run and sends runs.resume', (
    tester,
  ) async {
    final service = FakePipelineMonitorApiService();
    await tester.pumpWidget(
      _harness(
        CompactRunCard(
          row: _row(status: 'paused'),
          onOpen: () {},
        ),
        service: service,
      ),
    );

    expect(find.byKey(CompactRunsView.pauseKey(_run.id)), findsNothing);
    final resume = tester.widget<TextButton>(
      find.byKey(CompactRunsView.resumeKey(_run.id)),
    );
    expect(resume.onPressed, isNotNull);


    await tester.tap(find.byKey(CompactRunsView.resumeKey(_run.id)));
    await tester.pumpAndSettle();

    expect(service.resumedRunIds, [_run.id]);
  });

  testWidgets('Stop opens the confirm dialog and cancels the run on confirm', (tester) async {
    final service = FakePipelineMonitorApiService();
    await tester.pumpWidget(
      _harness(CompactRunCard(row: _row(), onOpen: () {}), service: service),
    );

    await tester.tap(find.byKey(CompactRunsView.stopKey(_run.id)));
    await tester.pumpAndSettle();

    expect(find.text('Stop this run?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
    await tester.pumpAndSettle();

    expect(service.cancelledRunIds, contains(_run.id));
  });

  testWidgets('does not overflow at 360px width', (tester) async {
    final service = FakePipelineMonitorApiService();
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _harness(CompactRunCard(row: _row(), onOpen: () {}), service: service),
    );

    expect(tester.takeException(), isNull);
  });
}
