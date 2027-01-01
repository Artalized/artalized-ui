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

import 'package:artalized_ui/artalized_ui.dart';

class FakePipelineOverviewApiService implements PipelineOverviewApiService {
  FakePipelineOverviewApiService({
    List<Pipeline>? initialPipelines,
    List<RunningRunSummary>? initialRunning,
    List<RunningRunSummary>? initialTerminal,
    this.shouldFail = false,
  }) : _pipelines = initialPipelines != null ? List.of(initialPipelines) : [],
       _running = initialRunning != null ? List.of(initialRunning) : [],
       _terminal = initialTerminal != null ? List.of(initialTerminal) : [];

  final List<Pipeline> _pipelines;
  final List<RunningRunSummary> _running;
  final List<RunningRunSummary> _terminal;
  final bool shouldFail;

  final List<String> subscribedRuns = [];

  final _runStateController = StreamController<RunStateChange>.broadcast();
  final _nodeStateController =
      StreamController<NodeRunStateChange>.broadcast();

  void emitRunState(RunStateChange event) => _runStateController.add(event);
  void emitNodeRunState(NodeRunStateChange event) =>
      _nodeStateController.add(event);

  // REQ-UI-102: lets a test simulate a pipeline registered after this fake
  // was constructed (e.g. by a New pipeline action against a separate
  // editor-service fake) becoming visible on the controller's next
  // `refreshPipelines()`.
  void addPipeline(Pipeline pipeline) => _pipelines.add(pipeline);

  @override
  Future<void> initialize(String projectId) async {
    if (shouldFail) throw PipelineApiException('injected failure');
  }

  @override
  Future<List<Pipeline>> listPipelines() async => List.of(_pipelines);

  @override
  Future<List<RunningRunSummary>> listRunningRuns(List<Pipeline> _) async =>
      List.of(_running);

  @override
  Future<TerminalRunsPage> listTerminalRuns(
    Pipeline pipeline, {
    int page = 0,
  }) async => TerminalRunsPage([
    for (final summary in _terminal)
      if (summary.pipelineId == pipeline.id) summary,
  ]);

  @override
  Future<void> subscribeRun(String runId) async {
    subscribedRuns.add(runId);
  }

  @override
  Future<void> unsubscribeRun(String runId) async {}

  @override
  Stream<RunStateChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<NodeRunStateChange> get nodeRunStateChanges =>
      _nodeStateController.stream;

  @override
  void dispose() {
    _runStateController.close();
    _nodeStateController.close();
  }
}
