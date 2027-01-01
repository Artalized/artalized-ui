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

// REQ-UI-082 task-12 (AC-008): guards that every offline demo fake feeding
// the workbench shell returns non-empty data for every sidebar section and
// every status bar item, so `flutter run -d linux -t lib/main_demo.dart`
// never shows three empty sidebar sections and three zeros in the status
// bar on first launch. `flutter run` itself is not the verification
// mechanism (per the project's UI verification rule) -- this unit-level
// guard against the demo fakes' own return values is.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('offline demo data feeding the workbench shell (AC-008)', () {
    test('DemoProjectApiService returns at least two projects, so the '
        "sidebar's project switcher has something to switch to", () async {
      final projects = await DemoProjectApiService().loadProjects();
      expect(projects.length, greaterThanOrEqualTo(2));
    });

    test('DemoRunningPipelinesApiService reports the seeded pipeline as '
        "running, so the sidebar's Runs section and the rail/status-bar "
        'active-run count are non-zero', () async {
      final service = DemoRunningPipelinesApiService();
      addTearDown(service.dispose);

      final pipelines = await service.listPipelines('demo-project');
      expect(pipelines, isNotEmpty);

      final runs = <String, List<PipelineRun>>{};
      for (final pipeline in pipelines) {
        runs[pipeline.id] = await service.listRunsForPipeline(
          'demo-project',
          pipeline.id,
        );
      }
      final runningRuns = runs.values
          .expand((rows) => rows)
          .where((run) => run.status == 'running' || run.status == 'queued');
      expect(
        runningRuns,
        isNotEmpty,
        reason: 'at least one demo pipeline must report a running run',
      );
    });

    test('DemoRunningPipelinesApiService answers the project-wide listing with '
        'the same active runs, each naming its pipeline', () async {
      final service = DemoRunningPipelinesApiService();
      addTearDown(service.dispose);

      final pipelines = await service.listPipelines('demo-project');
      final expectedRunIds = <String>{};
      for (final pipeline in pipelines) {
        for (final run in await service.listRunsForPipeline(
          'demo-project',
          pipeline.id,
        )) {
          if (run.status == 'running' || run.status == 'paused') {
            expectedRunIds.add(run.id);
          }
        }
      }

      final listed = await service.listRunsForProject(
        'demo-project',
        statuses: const ['running', 'paused'],
      );

      expect(listed, isNotEmpty);
      expect(listed.map((entry) => entry.run.id).toSet(), expectedRunIds);
      final namesById = {
        for (final pipeline in pipelines) pipeline.id: pipeline.name,
      };
      for (final entry in listed) {
        expect(entry.pipelineName, namesById[entry.pipelineId]);
      }
    });

    test("DemoRunningPipelinesApiService's subscribed run surfaces a "
        "hitl_needed node, so the sidebar's Needs You section and the "
        'status bar waiting-for-you count are non-zero', () async {
      final service = DemoRunningPipelinesApiService();
      addTearDown(service.dispose);

      final runningRun = (await service.listRunsForPipeline(
        'demo-project',
        'demo-pipeline',
      )).firstWhere((run) => run.status == 'running');

      final hitlNeeded = Completer<NodeRunStateChange>();
      final sub = service.nodeRunStateChanges.listen((event) {
        if (event.status == 'hitl_needed' && !hitlNeeded.isCompleted) {
          hitlNeeded.complete(event);
        }
      });
      addTearDown(sub.cancel);

      await service.subscribeRun(runningRun.id);
      final event = await hitlNeeded.future.timeout(const Duration(seconds: 2));
      expect(event.runId, runningRun.id);
    });

    // bug-003: the two stream controllers on this service were declared but
    // never fed, so every workbench aggregate derived from them was frozen
    // at its seeded value for the life of the demo session and demo step 8
    // ("watch the status bar move on its own") could never pass.
    test('DemoRunningPipelinesApiService pushes a repeating run/gate/finish '
        'loop once a project is subscribed, so the active-run and '
        'waiting-for-you aggregates move with no user action', () async {
      final service = DemoRunningPipelinesApiService(
        activityPhase: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);

      final runStates = <String>[];
      final nodeStates = <String>[];
      final loopComplete = Completer<void>();
      final runSub = service.runStateChanges.listen((event) {
        runStates.add(event.status);
        if (runStates.length >= 2 && !loopComplete.isCompleted) {
          loopComplete.complete();
        }
      });
      addTearDown(runSub.cancel);
      final nodeSub = service.nodeRunStateChanges.listen(
        (event) => nodeStates.add(event.status),
      );
      addTearDown(nodeSub.cancel);

      await service.subscribeProject('demo-project');
      await loopComplete.future.timeout(const Duration(seconds: 5));

      // A run that starts and then finishes is what moves the active-run
      // count off its seeded value in both directions. REQ-UI-089: the
      // finish literal is 'completed' (the run-status vocabulary
      // `isTerminalRunStatus` recognises), not 'succeeded' (a node
      // status) -- see `_advanceDemoActivity`'s leave-it-better-fix note.
      expect(runStates, containsAllInOrder(<String>['running', 'completed']));
      // A gate that opens and is then answered is what moves the
      // waiting-for-you count off its seeded value in both directions.
      expect(
        nodeStates,
        containsAllInOrder(<String>['hitl_needed', 'succeeded']),
      );
    });

    test(
      'DemoRunningPipelinesApiService stops its activity loop once every '
      'project is unsubscribed, so a torn-down shell leaves no live timer',
      () async {
        final service = DemoRunningPipelinesApiService(
          activityPhase: const Duration(milliseconds: 20),
        );
        addTearDown(service.dispose);

        final seen = <String>[];
        final sub = service.runStateChanges.listen(
          (event) => seen.add(event.status),
        );
        addTearDown(sub.cancel);

        await service.subscribeProject('demo-project');
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await service.unsubscribeProject('demo-project');
        final countAtUnsubscribe = seen.length;
        expect(countAtUnsubscribe, greaterThan(0));

        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(seen.length, countAtUnsubscribe);
      },
    );

    test('DemoIncidentsApiService reports at least one open incident, so the '
        "rail's Incidents badge and the status bar's open-incident count "
        'are non-zero', () async {
      final service = DemoIncidentsApiService();
      addTearDown(service.dispose);

      final open = await service.listIncidents(resolved: false);
      expect(open, isNotEmpty);
    });

    test("DemoPipelineMonitorApiService's thread list carries an unread "
        "thread, so the rail's Threads badge and the status bar's unread "
        'count are non-zero', () async {
      final service = DemoPipelineMonitorApiService();
      addTearDown(service.dispose);

      final threads = await service.listChatThreads('demo-run-12345678');
      expect(threads.where((t) => t.unreadCount > 0), isNotEmpty);
    });

    test("DemoPipelineOverviewApiService's pipeline list backs the "
        "sidebar's Pipelines section", () async {
      final service = DemoPipelineOverviewApiService();
      addTearDown(service.dispose);

      await service.initialize('demo-project');
      final pipelines = await service.listPipelines();
      expect(pipelines, isNotEmpty);
    });
  });

  // REQ-BUG-013 SHELL-10: Demo Project and Demo Sandbox must serve disjoint
  // fixture catalogs, each non-empty, so switching projects shows genuinely
  // different content instead of an identical workbench.
  group('Demo Project and Demo Sandbox serve disjoint fixtures', () {
    test('pipeline ids are disjoint and each project has at least one',
        () async {
      final pipelineApi = DemoPipelineApiService();
      final demoProjectPipelines = await pipelineApi.listPipelines(
        'demo-project',
      );
      final sandboxPipelines = await pipelineApi.listPipelines(
        'demo-project-sandbox',
      );

      expect(demoProjectPipelines, isNotEmpty);
      expect(sandboxPipelines, isNotEmpty);

      final demoProjectIds = demoProjectPipelines.map((p) => p.id).toSet();
      final sandboxIds = sandboxPipelines.map((p) => p.id).toSet();
      expect(demoProjectIds.intersection(sandboxIds), isEmpty);
    });

    test('run ids are disjoint and each project has at least one', () async {
      const activityPhase = Duration(milliseconds: 20);
      final pipelineApi = DemoPipelineApiService();
      final runningApi = DemoRunningPipelinesApiService(
        activityPhase: activityPhase,
      );
      addTearDown(runningApi.dispose);

      final demoProjectPipelines = await pipelineApi.listPipelines(
        'demo-project',
      );
      final sandboxPipelines = await pipelineApi.listPipelines(
        'demo-project-sandbox',
      );

      final demoProjectRunIds = <String>{};
      for (final pipeline in demoProjectPipelines) {
        for (final run in await runningApi.listRunsForPipeline(
          'demo-project',
          pipeline.id,
        )) {
          demoProjectRunIds.add(run.id);
        }
      }
      final sandboxRunIds = <String>{};
      for (final pipeline in sandboxPipelines) {
        for (final run in await runningApi.listRunsForPipeline(
          'demo-project-sandbox',
          pipeline.id,
        )) {
          sandboxRunIds.add(run.id);
        }
      }

      expect(demoProjectRunIds, isNotEmpty);
      expect(sandboxRunIds, isNotEmpty);
      expect(demoProjectRunIds.intersection(sandboxRunIds), isEmpty);
    });

    test('incident ids are disjoint and each project has at least one',
        () async {
      final incidentsApi = DemoIncidentsApiService();
      addTearDown(incidentsApi.dispose);

      final demoProjectIncidents = await incidentsApi.listIncidents(
        projectId: 'demo-project',
      );
      final sandboxIncidents = await incidentsApi.listIncidents(
        projectId: 'demo-project-sandbox',
      );

      expect(demoProjectIncidents, isNotEmpty);
      expect(sandboxIncidents, isNotEmpty);

      final demoProjectIds = demoProjectIncidents.map((i) => i.id).toSet();
      final sandboxIds = sandboxIncidents.map((i) => i.id).toSet();
      expect(demoProjectIds.intersection(sandboxIds), isEmpty);
    });
  });
}
