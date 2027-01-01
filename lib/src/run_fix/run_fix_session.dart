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
import '../models/run_fix.dart';
import 'run_fix_api_service.dart';

enum RunFixState {
  /// The helper is working: starting, explaining or building an edited proposal.
  working,

  /// Several nodes failed and the server asks which one to look at.
  choosingNode,

  /// A proposal waits for the person.
  proposal,

  /// The cause is explained and nothing is proposed.
  explained,

  /// Approved; the helper is applying the remedy.
  applying,

  /// The remedy is handled; [RunFixSession.result] names what comes next.
  applied,
  failed,
  cancelled,
}

/// REQ-UI-134: one hand-over of a failed run to the platform's helper, from
/// `runs.fix` to the run that follows an applied fix. It outlives the panel
/// and the monitor page, so the person can inspect the helper's own run and
/// come back to the open proposal.
class RunFixSession extends ChangeNotifier {
  RunFixSession({
    required RunFixApiService service,
    required this.helperPipeline,
    required this.projectId,
    required this.runId,
    this.bindingProfile,
    String? nodeId,
  }) : _service = service,
       _nodeId = nodeId;

  final RunFixApiService _service;
  final Pipeline helperPipeline;
  final String projectId;

  /// The failed run.
  final String runId;

  /// The failed run's binding profile, reused when a new run is started.
  final String? bindingProfile;

  String? _nodeId;
  String? _helperRunId;
  String? _gateNodeRunId;
  RunFixState _state = RunFixState.working;
  RunFixStep _step = RunFixStep.starting;
  bool _reconnecting = false;
  RunFixDocument? _proposal;
  RunFixDocument? _result;
  List<String> _failedNodes = const [];
  String? _message;
  String? _errorCode;
  bool _startingRun = false;
  StreamSubscription<RunFixEvent>? _events;
  bool _disposed = false;

  RunFixState get state => _state;
  RunFixStep get step => _step;
  bool get reconnecting => _reconnecting;

  /// The failed node, once named by the person or the server.
  String? get nodeId => _nodeId;

  /// The helper's own run, once started.
  String? get helperRunId => _helperRunId;

  /// The open proposal, or null when the gate's output could not be read.
  RunFixDocument? get proposal => _proposal;
  RunFixDocument? get result => _result;

  /// The nodes to choose from in [RunFixState.choosingNode].
  List<String> get failedNodes => _failedNodes;

  /// Why the last action failed, in the server's words.
  String? get message => _message;
  String? get errorCode => _errorCode;

  /// True while the continuation or new run is being started.
  bool get startingRun => _startingRun;

  /// Whether closing the panel still has something to decline.
  bool get isUndecided =>
      _state == RunFixState.working || _state == RunFixState.proposal;

  /// Whether there is anything to come back to.
  bool get isOpen =>
      isUndecided ||
      _state == RunFixState.applying ||
      _state == RunFixState.applied;

  Future<void> start() async {
    _step = RunFixStep.starting;
    _message = null;
    _errorCode = null;
    _transition(RunFixState.working);
    try {
      final started = await _service.start(
        projectId: projectId,
        runId: runId,
        nodeId: _nodeId,
      );
      _helperRunId = started.helperRunId;
      _nodeId = started.nodeId;
      if (_state == RunFixState.cancelled) {
        // Declined while the request was under way.
        await _cancelHelperRun();
      } else if (!_disposed) {
        _follow(started.helperRunId);
      }
    } on RunFixApiException catch (error) {
      if (_state == RunFixState.cancelled) return;
      final choosable =
          error.code == RunFixApiException.codeNodeRequired &&
          error.failedNodes.isNotEmpty;
      if (choosable) {
        _failedNodes = error.failedNodes;
        _transition(RunFixState.choosingNode);
      } else {
        _fail(error);
      }
    } catch (error) {
      if (_state != RunFixState.cancelled) _fail(error);
    }
  }

  Future<void> chooseNode(String nodeId) {
    _nodeId = nodeId;
    return start();
  }

  void _follow(String helperRunId) {
    _events = _service
        .watch(projectId: projectId, helperRunId: helperRunId)
        .listen(_onEvent, onError: (Object error) => _fail(error));
    notifyListeners();
  }

  void _onEvent(RunFixEvent event) {
    if (_disposed || _state == RunFixState.cancelled) return;
    _reconnecting = event is RunFixReconnecting;
    switch (event) {
      case RunFixProgress(:final step):
        _step = step ?? _step;
        notifyListeners();
      case RunFixReconnecting():
        notifyListeners();
      case RunFixProposalReady():
        _onProposal(event);
      case RunFixCompleted(:final result):
        _result = result;
        if (result == null) {
          _message = 'The helper finished, but its result could not be read.';
          _transition(RunFixState.failed);
        } else {
          _transition(RunFixState.applied);
        }
      case RunFixFailed(:final reason):
        _message = reason;
        _transition(RunFixState.failed);
      case RunFixCancelled():
        // An explanation ends its run itself and stays on screen.
        if (_state != RunFixState.explained) {
          _transition(RunFixState.cancelled);
        }
    }
  }

  void _onProposal(RunFixProposalReady event) {
    _proposal = event.proposal;
    _gateNodeRunId = event.nodeRunId;
    _message = null;
    final explanationOnly =
        event.proposal != null && !event.proposal!.isFixProposed;
    if (explanationOnly) {
      // There is nothing to decide, so the helper run is not left waiting.
      _transition(RunFixState.explained);
      unawaited(_cancelHelperRun());
    } else {
      _transition(RunFixState.proposal);
    }
  }

  /// Applies the open proposal. Does nothing for one that cannot be shown in
  /// full.
  Future<void> approve() async {
    if (!(_proposal?.canApprove ?? false)) return;
    await _decide(
      RunFixState.applying,
      RunFixStep.applying,
      (helperRunId, gate) => _service.approve(helperRunId, gate),
    );
  }

  /// Sends the changed file's edited text; the helper answers with a new
  /// proposal, which is then approved like the first.
  Future<void> submitEdit(String editedContent) => _decide(
    RunFixState.working,
    RunFixStep.preparing,
    (helperRunId, gate) =>
        _service.submitEdit(helperRunId, gate, editedContent),
  );

  Future<void> _decide(
    RunFixState next,
    RunFixStep step,
    Future<void> Function(String helperRunId, String gateNodeRunId) send,
  ) async {
    final helperRunId = _helperRunId;
    final gate = _gateNodeRunId;
    if (_state != RunFixState.proposal || helperRunId == null || gate == null) {
      return;
    }
    _message = null;
    _step = step;
    _transition(next);
    try {
      await send(helperRunId, gate);
    } catch (error) {
      // The gate is still open unless the watch has reported otherwise.
      if (_state == next) {
        _message = _describe(error);
        _transition(RunFixState.proposal);
      }
    }
  }

  /// Declines whatever is open: the helper run is cancelled and nothing is
  /// applied. Does nothing once a proposal was approved. Returns why the helper
  /// run could not be cancelled, or null.
  Future<String?> decline() async {
    if (_state == RunFixState.choosingNode) {
      _transition(RunFixState.cancelled);
    }
    if (!isUndecided) return null;
    _transition(RunFixState.cancelled);
    unawaited(_events?.cancel());
    _events = null;
    return _cancelHelperRun();
  }

  Future<String?> _cancelHelperRun() async {
    final helperRunId = _helperRunId;
    if (helperRunId == null) return null;
    String? failure;
    try {
      await _service.cancel(projectId: projectId, helperRunId: helperRunId);
    } catch (error) {
      failure = _describe(error);
    }
    return failure;
  }

  /// Continues the failed run on the workspace as it is now. Returns the
  /// continuation's run id, or null when the server refused ([message]).
  Future<String?> continueRun() =>
      _startRun(() => _service.continueRun(projectId: projectId, runId: runId));

  /// Starts the new run the result offers, or returns null on a refusal
  /// ([message]).
  Future<({Pipeline pipeline, String runId})?> startNewRun(
    RunFixNewTrigger trigger,
  ) => _startRun(
    () => _service.startNewRun(
      projectId: projectId,
      trigger: trigger,
      bindingProfile: bindingProfile,
    ),
  );

  Future<T?> _startRun<T extends Object>(Future<T> Function() request) async {
    if (_startingRun) return null;
    _startingRun = true;
    _message = null;
    notifyListeners();
    T? started;
    try {
      started = await request();
    } catch (error) {
      _message = _describe(error);
    }
    _startingRun = false;
    if (!_disposed) notifyListeners();
    return started;
  }

  static String _describe(Object error) =>
      error is RunFixApiException ? error.message : '$error';

  void _fail(Object error) {
    _message = _describe(error);
    _errorCode = error is RunFixApiException ? error.code : null;
    _transition(RunFixState.failed);
  }

  void _transition(RunFixState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  /// Stops following the helper run without deciding it.
  @override
  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    super.dispose();
  }
}
