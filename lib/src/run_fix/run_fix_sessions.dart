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

import '../models/pipeline.dart';
import 'run_fix_api_service.dart';
import 'run_fix_session.dart';

/// REQ-UI-134: whether the active server offers the failed-run helper, per
/// project, and the hand-overs still open. App-wide, because the person may
/// leave the failed run's monitor while a proposal waits.
class RunFixSessions extends ChangeNotifier {
  RunFixSessions(this._service);

  final RunFixApiService _service;
  final Map<String, Pipeline> _helperByProject = {};
  final List<RunFixSession> _sessions = [];
  bool _unsupported = false;
  bool _disposed = false;

  // Grows with [clear], so an answer from the previous server is dropped.
  int _generation = 0;

  /// The helper pipeline of [projectId], or null while the server is not known
  /// to offer it.
  Pipeline? helperOf(String projectId) =>
      _unsupported ? null : _helperByProject[projectId];

  /// Asks the server whether [projectId] has the helper. A failed lookup leaves
  /// the previous answer.
  Future<void> refreshAvailability(String projectId) async {
    final generation = _generation;
    final Pipeline? helper;
    try {
      helper = await _service.findHelper(projectId);
    } catch (_) {
      return;
    }
    if (_disposed || generation != _generation) return;
    final known = _helperByProject[projectId];
    if (helper == null) {
      _helperByProject.remove(projectId);
    } else {
      _helperByProject[projectId] = helper;
    }
    if (known?.id != helper?.id) notifyListeners();
  }

  /// The open hand-over of [runId], for [nodeId] when given.
  RunFixSession? openSession(String runId, {String? nodeId}) => _sessions
      .where(
        (session) =>
            session.isOpen &&
            session.runId == runId &&
            (nodeId == null || session.nodeId == nodeId),
      )
      .firstOrNull;

  /// Returns the open hand-over, or starts one.
  RunFixSession openOrStart({
    required Pipeline helper,
    required String projectId,
    required String runId,
    String? nodeId,
    String? bindingProfile,
  }) {
    final open = openSession(runId, nodeId: nodeId);
    if (open != null) return open;
    final session = RunFixSession(
      service: _service,
      helperPipeline: helper,
      projectId: projectId,
      runId: runId,
      nodeId: nodeId,
      bindingProfile: bindingProfile,
    )..addListener(notifyListeners);
    _sessions.add(session);
    unawaited(session.start());
    return session;
  }

  /// Continues the failed run [runId] without the helper and returns the
  /// continuation's run id.
  Future<String> continueRun({
    required String projectId,
    required String runId,
  }) => _service.continueRun(projectId: projectId, runId: runId);

  /// Drops [session] unless there is something to come back to.
  void release(RunFixSession session) {
    if (session.errorCode == RunFixApiException.codeUnsupported) {
      _unsupported = true;
    } else if (session.errorCode == RunFixApiException.codeHelperUnavailable) {
      _helperByProject.remove(session.projectId);
    }
    if (!session.isOpen) _drop(session);
    notifyListeners();
  }

  /// Ends [session]: its follow-up run was started.
  void finish(RunFixSession session) {
    _drop(session);
    notifyListeners();
  }

  void _drop(RunFixSession session) {
    if (_sessions.remove(session)) session.dispose();
  }

  /// Forgets everything known about the previous server.
  void clear() {
    _generation++;
    _unsupported = false;
    _helperByProject.clear();
    for (final session in [..._sessions]) {
      _drop(session);
    }
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }
}
