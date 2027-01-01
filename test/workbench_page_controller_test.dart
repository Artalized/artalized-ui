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

// REQ-UI-136: the workbench's one navigation model -- open in place, history,
// the unsaved-changes question, and what a relaunch restores.

import 'dart:async';
import 'dart:convert';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _runA = WorkbenchPage(
  id: 'runMonitor:run-a',
  kind: WorkbenchPageKind.runMonitor,
  title: 'alpha',
  pipelineId: 'p-1',
  runId: 'run-a',
);
const _runB = WorkbenchPage(
  id: 'runMonitor:run-b',
  kind: WorkbenchPageKind.runMonitor,
  title: 'beta',
  pipelineId: 'p-2',
  runId: 'run-b',
);
const _editor = WorkbenchPage(
  id: 'pipelineEditor:p-1',
  kind: WorkbenchPageKind.pipelineEditor,
  title: 'alpha',
  pipelineId: 'p-1',
);

WorkbenchPageController _controller({WorkbenchLocation? restored}) {
  final controller = WorkbenchPageController(
    projectId: 'proj-1',
    preferences: WorkbenchPreferences(),
    restored: restored,
  );
  addTearDown(controller.dispose);
  return controller;
}

Future<WorkbenchLocation?> _saved([String projectId = 'proj-1']) async {
  await Future<void>.delayed(Duration.zero);
  return (await WorkbenchPreferences().load(projectId)).location;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('one page at a time', () {
    test('lands on the Overview with nothing recorded', () {
      final pages = _controller();
      expect(pages.activeDestination, WorkbenchDestination.overview);
      expect(pages.activePage, isNull);
      expect(pages.canGoBack, isFalse);
    });

    test('a page replaces a destination and a destination a page', () {
      final pages = _controller()..open(_runA);
      expect(pages.activePage, _runA);
      expect(pages.activeDestination, isNull);

      pages.open(_editor);
      expect(pages.activePage, _editor);

      pages.selectDestination(WorkbenchDestination.runs);
      expect(pages.activePage, isNull);
      expect(pages.activeDestination, WorkbenchDestination.runs);
    });

    test('asking for the page shown counts as a request and adds no history', () {
      final pages = _controller()..open(_runA);
      final requests = pages.activationCount;
      pages.open(_runA);
      expect(pages.activationCount, requests + 1);

      pages.goBack();
      expect(pages.activeDestination, WorkbenchDestination.overview);
      expect(pages.canGoBack, isFalse);
    });
  });

  group('history', () {
    test('back and forward walk the pages visited', () {
      final pages = _controller()
        ..selectDestination(WorkbenchDestination.runs)
        ..open(_runA)
        ..open(_runB);

      pages.goBack();
      expect(pages.activePage?.id, _runA.id);
      pages.goBack();
      expect(pages.activeDestination, WorkbenchDestination.runs);
      pages.goForward();
      expect(pages.activePage?.id, _runA.id);
      pages.goForward();
      expect(pages.activePage?.id, _runB.id);
      expect(pages.canGoForward, isFalse);
    });

    test('is a no-op at both ends', () async {
      final pages = _controller();
      var notified = 0;
      pages.addListener(() => notified++);
      expect(await pages.goBack(), isFalse);
      expect(await pages.goForward(), isFalse);
      expect(notified, 0);
    });

    test('opening a page drops what lay ahead', () {
      final pages = _controller()
        ..open(_runA)
        ..goBack()
        ..open(_runB);
      expect(pages.canGoForward, isFalse);
      pages.goBack();
      expect(pages.activeDestination, WorkbenchDestination.overview);
    });

    test('a run keeps the node it was left on, going back and opened again', () {
      final pages = _controller()
        ..open(_runA)
        ..setNodeId(_runA.id, 'build')
        ..open(_runB);
      pages.goBack();
      expect(pages.activePage?.nodeId, 'build');

      pages
        ..selectDestination(WorkbenchDestination.runs)
        ..open(_runA);
      expect(pages.activePage?.nodeId, 'build');

      // A caller naming a node wins.
      pages
        ..selectDestination(WorkbenchDestination.runs)
        ..open(_runA.withNodeId('deploy'));
      expect(pages.activePage?.nodeId, 'deploy');
    });
  });

  group('unsaved changes', () {
    late List<WorkbenchPage> asked;
    late bool answer;

    WorkbenchPageController dirtyEditor() {
      asked = [];
      answer = false;
      final pages = _controller();
      pages
        ..leaveGuard = (page) async {
          asked.add(page);
          return answer;
        }
        ..open(_runA)
        ..open(_editor)
        ..markDirty(_editor.id, true);
      return pages;
    }

    test('every way out asks, and staying changes nothing', () async {
      final pages = dirtyEditor();
      expect(
        await pages.goTo(const WorkbenchLocation.page(_runB)),
        isFalse,
      );
      expect(
        await pages.goTo(
          const WorkbenchLocation.destination(WorkbenchDestination.runs),
        ),
        isFalse,
      );
      expect(await pages.goBack(), isFalse);
      expect(await pages.confirmLeave(), isFalse);

      expect(asked, List.filled(4, _editor));
      expect(pages.activePage, _editor);
      expect(pages.hasUnsavedChanges, isTrue);
    });

    test('leaving is allowed once, and the next page is clean', () async {
      final pages = dirtyEditor();
      answer = true;
      expect(await pages.goBack(), isTrue);
      expect(pages.activePage, _runA);
      expect(pages.hasUnsavedChanges, isFalse);

      // Forward reopens the editor from its saved file, so nothing is unsaved.
      pages.goForward();
      expect(pages.activePage, _editor);
      expect(pages.hasUnsavedChanges, isFalse);
      expect(asked, hasLength(1));
    });

    test('re-selecting the editor itself does not ask', () async {
      final pages = dirtyEditor()..open(_editor);
      expect(asked, isEmpty);
      expect(pages.hasUnsavedChanges, isTrue);
    });

    test('a second request while the question is open is refused', () async {
      final pages = dirtyEditor();
      final reply = Completer<bool>();
      pages.leaveGuard = (_) => reply.future;
      final first = pages.goBack();
      expect(await pages.goTo(const WorkbenchLocation.page(_runB)), isFalse);
      reply.complete(true);
      expect(await first, isTrue);
      expect(pages.activePage, _runA);
    });

    test('with nobody to ask, the changes are kept', () async {
      final pages = dirtyEditor()..leaveGuard = null;
      expect(await pages.goBack(), isFalse);
      expect(pages.activePage, _editor);
    });

    test('a save runs the registered handler and reports its outcome', () async {
      final pages = dirtyEditor();
      expect(await pages.requestSave(_editor.id), isFalse);
      pages.registerSaveHandler(_editor.id, () async => true);
      expect(await pages.requestSave(_editor.id), isTrue);
      pages.unregisterSaveHandler(_editor.id);
      expect(await pages.requestSave(_editor.id), isFalse);
    });
  });

  group('what a relaunch restores', () {
    test('the page last shown, with its node', () async {
      _controller()
        ..open(_runA)
        ..setNodeId(_runA.id, 'build');
      final saved = await _saved();
      expect(saved?.page, _runA.withNodeId('build'));

      final relaunched = _controller(restored: saved);
      expect(relaunched.activePage, _runA.withNodeId('build'));
      expect(relaunched.canGoBack, isFalse);
    });

    test('the destination last shown', () async {
      _controller()
        ..open(_runA)
        ..selectDestination(WorkbenchDestination.packs);
      expect((await _saved())?.destination, WorkbenchDestination.packs);
    });

    test('tab state saved by an older build is ignored and not kept', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'workbench/proj-1': jsonEncode(<String, dynamic>{
          'openTabs': [
            {
              'id': _runA.id,
              'kind': 'runMonitor',
              'title': 'alpha',
              'runId': 'run-a',
              'pinned': true,
            },
          ],
          'activeTabId': _runA.id,
          'activeDestination': 'packs',
          'sidebarWidth': 333,
        }),
      });
      final state = await WorkbenchPreferences().load('proj-1');
      expect(state.location, isNull);
      expect(state.sidebarWidth, 333);
      expect(
        state.toMap().keys,
        isNot(anyOf(contains('openTabs'), contains('activeTabId'))),
      );
    });

    test('a restored page whose pipeline is gone gives way to the Overview', () {
      final pages = _controller(restored: const WorkbenchLocation.page(_runA));
      pages.dropRestoredIfGone((_) => false);
      expect(pages.activeDestination, WorkbenchDestination.overview);
    });

    test('a page the user opened is never taken away', () {
      final pages = _controller(restored: const WorkbenchLocation.page(_runA))
        ..open(_runB)
        ..dropRestoredIfGone((_) => false);
      expect(pages.activePage, _runB);
    });
  });

  test('a project switch lands on the Overview with an empty history', () async {
    final pages = _controller()
      ..open(_runA)
      ..setNodeId(_runA.id, 'build')
      ..resetForProject('proj-2');
    expect(pages.projectId, 'proj-2');
    expect(pages.activeDestination, WorkbenchDestination.overview);
    expect(pages.canGoBack, isFalse);
    pages.open(_runB);
    expect((await _saved('proj-2'))?.page, _runB);
    expect((await _saved())?.page?.id, _runA.id);
  });

  test('requests handed to a page are consumed once', () {
    final pages = _controller()
      ..requestAnswer(_runA.id, 'gate')
      ..requestEditorTabIndex('p-1', 2)
      ..requestLaunch('p-1')
      ..requestRunsFilter(RunsStatusFilter.failed)
      ..requestProjectFocus('proj-1');
    expect(pages.consumeAnswer(_runA.id), 'gate');
    expect(pages.consumeAnswer(_runA.id), isNull);
    expect(pages.consumeEditorTabIndex('p-1'), 2);
    expect(pages.consumeEditorTabIndex('p-1'), isNull);
    expect(pages.consumeLaunch(), 'p-1');
    expect(pages.consumeLaunch(), isNull);
    expect(pages.consumeRunsFilter(), RunsStatusFilter.failed);
    expect(pages.consumeRunsFilter(), isNull);
    expect(pages.consumeProjectFocus(), 'proj-1');
    expect(pages.consumeProjectFocus(), isNull);
  });
}
