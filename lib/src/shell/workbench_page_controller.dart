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

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'runs_status_filter.dart';
import 'workbench_destination.dart';
import 'workbench_location.dart';
import 'workbench_page.dart';
import 'workbench_preferences.dart';

/// Asks the user what to do with [page]'s unsaved changes. True when the page
/// may be left (its changes were saved, or the user discarded them).
typedef WorkbenchLeaveGuard = Future<bool> Function(WorkbenchPage page);

// REQ-UI-136: the workbench's one navigation model, for desktop and phone.
// Holds the pages visited and which one is shown; every surface opens a page or
// a rail destination through here, in place of the current one. The current
// location is persisted through [WorkbenchPreferences], so a relaunch restores
// it; the history itself is per session and per project.
//
// Leaving a pipeline editor with unsaved changes runs [leaveGuard] first, on
// every route: opening another page, a destination, back, forward and (through
// [confirmLeave]) a project or server switch, sign-out and closing the app.
class WorkbenchPageController extends ChangeNotifier {
  WorkbenchPageController({
    required String projectId,
    required WorkbenchPreferences preferences,
    WorkbenchLocation? restored,
  }) : _projectId = projectId,
       _preferences = preferences,
       _history = [restored ?? WorkbenchLocation.landing],
       _restoredId = restored?.id;

  String _projectId;
  final WorkbenchPreferences _preferences;
  final List<WorkbenchLocation> _history;
  int _index = 0;
  String? _restoredId;

  String get projectId => _projectId;

  WorkbenchLocation get location => _history[_index];

  /// The run monitor or pipeline editor shown, or null while a destination is.
  WorkbenchPage? get activePage => location.page;

  /// The rail destination shown, or null while a page is.
  WorkbenchDestination? get activeDestination => location.destination;

  bool get canGoBack => _index > 0;
  bool get canGoForward => _index < _history.length - 1;

  /// Counts navigation requests, so a listener can tell "this was asked for
  /// again" apart from an unrelated notification that leaves the location as it
  /// is (the Projects page reloads its list on the former only).
  int _activationCount = 0;
  int get activationCount => _activationCount;

  // The node each run monitor was last left on, so a run opened again from a
  // list returns to it.
  final Map<String, String> _lastNodeByPageId = <String, String>{};

  // -- Navigation -----------------------------------------------------------

  /// Shows [page] in place of the current one. Asking for the page already
  /// shown adds nothing to the history.
  void open(WorkbenchPage page) {
    final nodeId = page.nodeId ?? _lastNodeByPageId[page.id];
    unawaited(goTo(WorkbenchLocation.page(page.withNodeId(nodeId))));
  }

  /// Shows [destination] in the main area.
  void selectDestination(WorkbenchDestination destination) =>
      unawaited(goTo(WorkbenchLocation.destination(destination)));

  /// Shows [target]. Resolves to false when the user chose to stay on a page
  /// with unsaved changes. Takes effect at once when nothing needs asking.
  Future<bool> goTo(WorkbenchLocation target) {
    if (target.id == location.id) {
      _activationCount++;
      notifyListeners();
      return SynchronousFuture<bool>(true);
    }
    return _leaveThen(() {
      _history
        ..removeRange(_index + 1, _history.length)
        ..add(target);
      _index = _history.length - 1;
    });
  }

  /// Shows the page visited before this one, if any.
  Future<bool> goBack() => _step(-1);

  /// Shows the page [goBack] left, if any.
  Future<bool> goForward() => _step(1);

  Future<bool> _step(int step) {
    final target = _index + step;
    if (target < 0 || target >= _history.length) {
      return SynchronousFuture<bool>(false);
    }
    return _leaveThen(() => _index = target);
  }

  Future<bool> _leaveThen(VoidCallback move) {
    if (!hasUnsavedChanges) {
      _commit(move);
      return SynchronousFuture<bool>(true);
    }
    return confirmLeave().then((mayLeave) {
      if (!mayLeave || _disposed) return false;
      _commit(move);
      return true;
    });
  }

  void _commit(VoidCallback move) {
    move();
    _dirtyPageId = null;
    _activationCount++;
    unawaited(persist());
    notifyListeners();
  }

  // -- Unsaved changes ------------------------------------------------------

  /// Asks about unsaved changes; without one they are never left.
  WorkbenchLeaveGuard? leaveGuard;

  String? _dirtyPageId;
  final Map<String, Future<bool> Function()> _saveHandlers =
      <String, Future<bool> Function()>{};
  bool _isAsking = false;

  /// Whether the page shown has changes that leaving it would lose.
  bool get hasUnsavedChanges =>
      _dirtyPageId != null && _dirtyPageId == activePage?.id;

  /// Records whether [pageId] (a mounted pipeline editor) has unsaved changes.
  void markDirty(String pageId, bool dirty) {
    final next = dirty ? pageId : null;
    if (!dirty && _dirtyPageId != pageId || _dirtyPageId == next) return;
    _dirtyPageId = next;
    notifyListeners();
  }

  /// Whether the current page may be left: true at once with nothing unsaved,
  /// else what the user answers. For a route that replaces the whole workbench
  /// (project or server switch, sign-out, closing the app); navigation inside
  /// it asks by itself. While a question is open, another request is refused.
  Future<bool> confirmLeave() async {
    final page = activePage;
    final guard = leaveGuard;
    if (!hasUnsavedChanges || page == null) return true;
    if (_isAsking || guard == null) return false;
    _isAsking = true;
    try {
      return await guard(page);
    } finally {
      _isAsking = false;
    }
  }

  /// Registers [handler] as [pageId]'s save action -- called by the mounted
  /// editor, so the guard can save without holding its controller.
  void registerSaveHandler(String pageId, Future<bool> Function() handler) {
    _saveHandlers[pageId] = handler;
  }

  /// Unregisters [pageId]'s save handler (its editor unmounted).
  void unregisterSaveHandler(String pageId) => _saveHandlers.remove(pageId);

  /// Runs [pageId]'s save action; false when it failed or none is registered.
  Future<bool> requestSave(String pageId) async {
    final handler = _saveHandlers[pageId];
    return handler != null && await handler();
  }

  // -- Page state -----------------------------------------------------------

  /// Records [nodeId] as the node [pageId] (a `runMonitor` page) is focused on,
  /// so back, a reopened run and a relaunch return to that selection
  /// (REQ-UI-099 bug-007). No-op when [pageId] is not shown or already on it.
  void setNodeId(String pageId, String? nodeId) {
    final page = activePage;
    if (page == null || page.id != pageId || page.nodeId == nodeId) return;
    _history[_index] = WorkbenchLocation.page(page.withNodeId(nodeId));
    if (nodeId == null) {
      _lastNodeByPageId.remove(pageId);
    } else {
      _lastNodeByPageId[pageId] = nodeId;
    }
    unawaited(persist());
    notifyListeners();
  }

  /// REQ-UI-082 AC-003 (DEV-003): replaces the page restored at launch with the
  /// landing destination when [exists] says its entity is gone. Only while it is
  /// still the one shown, so a page the user opened is never taken away.
  void dropRestoredIfGone(bool Function(WorkbenchPage page) exists) {
    final page = activePage;
    final restoredId = _restoredId;
    _restoredId = null;
    if (page == null || page.id != restoredId || exists(page)) return;
    _history[_index] = WorkbenchLocation.landing;
    unawaited(persist());
    notifyListeners();
  }

  /// Re-points this controller at [projectId] in place, on the landing
  /// destination with an empty history: the pages visited belong to the project
  /// left. The caller asks [confirmLeave] first.
  void resetForProject(String projectId) {
    _projectId = projectId;
    _history
      ..clear()
      ..add(WorkbenchLocation.landing);
    _index = 0;
    _restoredId = null;
    _dirtyPageId = null;
    _lastNodeByPageId.clear();
    _activationCount++;
    notifyListeners();
  }

  /// Saves the current location as the one a relaunch restores.
  Future<void> persist() {
    final current = location;
    return _preferences.update(
      _projectId,
      (onDisk) => onDisk.copyWith(location: current),
    );
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // -- Requests handed to a page --------------------------------------------

  // REQ-UI-092 AC-003: which side-panel tab a pipeline editor shows the next
  // time it builds. Keyed by pipelineId, since it is consumed before the page
  // necessarily exists.
  final Map<String, int> _pendingEditorTabIndex = <String, int>{};

  /// Records that the editor of [pipelineId] should show its side-panel tab
  /// [tabIndex].
  void requestEditorTabIndex(String pipelineId, int tabIndex) {
    _pendingEditorTabIndex[pipelineId] = tabIndex;
  }

  /// Consumes (removes) and returns the tab index requested for [pipelineId].
  int? consumeEditorTabIndex(String pipelineId) =>
      _pendingEditorTabIndex.remove(pipelineId);

  // REQ-UI-096 AC3: which node a `runMonitor` page should land answer-focused
  // on -- set by a Needs-you entry point just before it opens the page, consumed
  // by that page's `PipelineMonitorScreen` once its run is loaded.
  final Map<String, String> _pendingAnswerNode = <String, String>{};

  /// Records that the `runMonitor` page [pageId] should land answer-focused on
  /// [nodeId] -- see `openRunToAnswer`.
  void requestAnswer(String pageId, String nodeId) {
    _pendingAnswerNode[pageId] = nodeId;
  }

  /// Consumes (removes) and returns the node [pageId] should land on.
  String? consumeAnswer(String pageId) => _pendingAnswerNode.remove(pageId);

  // REQ-BUG-026: `runMonitor` pages that should open their run's notes, the
  // run-level counterpart of [_pendingAnswerNode].
  final Set<String> _pendingRunNotes = <String>{};

  /// Records that the `runMonitor` page [pageId] should open its run's notes --
  /// see `openRunThread`.
  void requestRunNotes(String pageId) => _pendingRunNotes.add(pageId);

  /// Consumes (removes) and returns whether [pageId] should open its run's
  /// notes.
  bool consumeRunNotes(String pageId) => _pendingRunNotes.remove(pageId);

  // REQ-UI-097 AC3: which pipeline the Overview destination should open its
  // docked launch panel for.
  String? _pendingLaunchPipelineId;

  /// Records that the Overview destination should open its docked launch panel
  /// for [pipelineId], and tells the (always mounted) surface.
  void requestLaunch(String pipelineId) {
    _pendingLaunchPipelineId = pipelineId;
    notifyListeners();
  }

  /// Consumes (removes) and returns the pipeline to launch, if any.
  String? consumeLaunch() {
    final pipelineId = _pendingLaunchPipelineId;
    _pendingLaunchPipelineId = null;
    return pipelineId;
  }

  // REQ-UI-135: what the Runs and Projects pages should show the next time
  // they are asked for.
  RunsStatusFilter? _pendingRunsFilter;
  String? _pendingProjectFocus;

  /// Records that the Runs page should show [filter]'s runs.
  void requestRunsFilter(RunsStatusFilter filter) {
    _pendingRunsFilter = filter;
    notifyListeners();
  }

  /// Consumes (removes) and returns the requested Runs filter, if any.
  RunsStatusFilter? consumeRunsFilter() {
    final filter = _pendingRunsFilter;
    _pendingRunsFilter = null;
    return filter;
  }

  /// Records that the Projects page should bring [projectId] into view and
  /// focus it.
  void requestProjectFocus(String projectId) {
    _pendingProjectFocus = projectId;
    notifyListeners();
  }

  /// Consumes (removes) and returns the project to focus, if any.
  String? consumeProjectFocus() {
    final projectId = _pendingProjectFocus;
    _pendingProjectFocus = null;
    return projectId;
  }
}
