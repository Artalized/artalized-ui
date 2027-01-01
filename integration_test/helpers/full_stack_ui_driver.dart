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

// Drives a canonical scenario end to end through the REAL Flutter application
// against a REAL running server (REQ-UI-057).
//
// This is deliberately NOT `helpers/scenario_driver.dart`. That driver is a raw
// WebSocket client: it bypasses the app's services and screens, and the canvas
// assertion that accompanies it pumps an isolated `CanvasDagRenderer` with a
// hand-built snapshot. Here every action goes through the widgets a human uses:
//
//   * the run is triggered from the real launcher screen (fill the declared
//     inputs, tap Run) — never by sending `trigger_pipeline` directly;
//   * HITL answers are typed into the real node-thread input and submitted with
//     its real Send/Accept controls;
//   * node state is READ BACK off the `DagNodeWidget`s the running monitor
//     screen actually rendered.
//
// The scenario steps come from the canonical YAML (`helpers/scenario_loader`),
// the same file the REQ-PIPELINE-044 server-API runner consumes, so the two e2e
// layers cannot drift.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_server.dart';
import 'pump_helpers.dart';
import 'shell_navigation.dart';
import 'scenario_loader.dart';

/// Session store seeded with the shared anonymous token a `--no-auth` server
/// accepts, so the real app authenticates without a real login.
class NoAuthSessionStore implements SecureSessionStore {
  PersistedSession? _session = const PersistedSession(
    sessionToken: '',
    userId: 'anonymous',
  );

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}

/// The state the running monitor screen currently RENDERS for [nodeId], or null
/// when that node is not on screen yet.
///
/// Reads the live `DagNodeWidget` the monitor built — the same widget the user
/// looks at — rather than re-rendering a snapshot in isolation.
DagNodeState? renderedNodeState(WidgetTester tester, String nodeId) {
  final elements = find.byKey(DagNodeWidget.nodeKey(nodeId)).evaluate();
  if (elements.isEmpty) return null;
  return (elements.first.widget as DagNodeWidget).node.state;
}

/// Outcome of one full-stack scenario run: the run the app actually triggered,
/// plus the terminal node states the monitor screen rendered for it.
class FullStackRunOutcome {
  const FullStackRunOutcome({
    required this.runId,
    required this.renderedTerminalStates,
  });

  /// The run id the server recorded for the run the launcher triggered.
  final String runId;

  /// nodeId → the state the monitor screen rendered when the run finished.
  final Map<String, DagNodeState> renderedTerminalStates;
}

/// Boots the real [ArtalizedApp] against [serverHttpUrl] with its real
/// WebSocket services (no fakes), drives [scenario] through the launcher,
/// monitor and HITL widgets, and returns what the app ended up rendering.
///
/// The caller is responsible for the reachable-server / registered-pipeline
/// skip checks; this function assumes both hold.
Future<FullStackRunOutcome> runScenarioThroughRealApp(
  WidgetTester tester, {
  required LoadedScenario scenario,
  required LiveDevelopmentPipeline live,
  required String serverHttpUrl,
}) async {
  // A tall, wide surface so the whole pipeline DAG is laid out at once: the
  // list renderer builds its levels lazily, and a node scrolled out of the
  // viewport is neither readable nor tappable.
  tester.view.physicalSize = const Size(1600, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final runIdsBefore = (await fetchRunIds(
    projectId: live.projectId,
    pipelineId: live.pipelineId,
    serverHttpUrl: serverHttpUrl,
  )).toSet();

  await _bootRealApp(tester, serverHttpUrl: serverHttpUrl);
  await _openProject(tester, live.projectName);
  await _openLauncher(tester, live.pipelineId);

  final trigger = scenario.testCase.steps.whereType<TriggerStep>().firstOrNull;
  if (trigger == null) {
    throw StateError(
      'Scenario ${scenario.path} declares no trigger step — a full-stack run '
      'has nothing to launch from the launcher screen.',
    );
  }
  await _fillAndSubmitLauncher(tester, trigger.inputs);
  await _awaitMonitorDag(tester);

  final runId = await _resolveTriggeredRunId(
    live: live,
    serverHttpUrl: serverHttpUrl,
    runIdsBefore: runIdsBefore,
  );

  await _driveScenarioSteps(tester, scenario);

  final renderedTerminalStates = <String, DagNodeState>{
    for (final nodeId in _scenarioNodeIds(scenario))
      nodeId: ?renderedNodeState(tester, nodeId),
  };

  return FullStackRunOutcome(
    runId: runId,
    renderedTerminalStates: renderedTerminalStates,
  );
}

/// Every node id the scenario refers to, in first-mention order.
Set<String> _scenarioNodeIds(LoadedScenario scenario) => {
  for (final step in scenario.testCase.steps) ?_nodeOf(step),
};

String? _nodeOf(TestStep step) => switch (step) {
  WaitStateStep() => step.node,
  AssertStateStep() => step.node,
  AssertOutputStep() => step.node,
  HitlSendStep() => step.node,
  HitlAcceptStep() => step.node,
  HitlChoiceStep() => step.node,
  _ => null,
};

Future<void> _bootRealApp(
  WidgetTester tester, {
  required String serverHttpUrl,
}) async {
  await tester.pumpWidget(
    ArtalizedApp(
      initialServerUrl: serverHttpUrl,
      sessionStore: NoAuthSessionStore(),
      // A slow poll keeps the connection banner honest without scheduling a
      // frame every few hundred milliseconds for the whole run.
      connectionPollInterval: const Duration(seconds: 5),
      connectionRequestTimeout: const Duration(seconds: 2),
    ),
  );
  await tester.pump();
  await waitForWorkbench(tester);
}

Future<void> _openProject(WidgetTester tester, String projectName) async {
  // Launch opens the workbench on the home project (REQ-UI-120); a specific
  // project is reached through the rail's Projects menu.
  await openProjectInShell(tester, projectName: projectName);
  await pumpUntil(
    tester,
    () => find.byType(ProjectOverviewTab).evaluate().isNotEmpty,
    description: 'the pipeline overview screen',
    timeout: const Duration(seconds: 30),
  );
}

Future<void> _openLauncher(WidgetTester tester, String pipelineId) async {
  final tile = find.byKey(ValueKey('available-$pipelineId'));
  await pumpUntil(
    tester,
    () => find.byKey(ProjectOverviewTab.availableListKey).evaluate().isNotEmpty,
    description: 'the available-pipelines list',
    timeout: const Duration(seconds: 30),
  );
  // The overview lists every registered pipeline (packs included), so the
  // target tile is usually below the fold and must be scrolled into view before
  // its Run control can be tapped.
  if (tile.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(ProjectOverviewTab.availableListKey),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 200,
    );
  }
  await tester.ensureVisible(tile.first);
  await tester.pump();
  final runButton = find.descendant(
    of: tile,
    matching: find.byKey(ProjectOverviewTab.runPipelineKey),
  );
  await tester.tap(runButton.first);
  await tester.pump();
  await pumpUntil(
    tester,
    () => find.byType(PipelineLauncherScreen).evaluate().isNotEmpty,
    description: 'the pipeline launcher screen',
    timeout: const Duration(seconds: 30),
  );
}

Future<void> _fillAndSubmitLauncher(
  WidgetTester tester,
  Map<String, String> inputs,
) async {
  await pumpUntil(
    tester,
    () => find
        .byKey(PipelineLauncherScreen.submitButtonKey)
        .evaluate()
        .isNotEmpty,
    description: 'the launcher form after pipeline.scan_inputs resolves',
    timeout: const Duration(seconds: 30),
  );

  for (final entry in inputs.entries) {
    await _enterLauncherInput(tester, entry.key, entry.value);
  }

  await tester.tap(find.byKey(PipelineLauncherScreen.submitButtonKey));
  await tester.pump();
  await pumpUntil(
    tester,
    () => find.byType(PipelineMonitorScreen).evaluate().isNotEmpty,
    description: 'the monitor screen after the launcher triggered the run',
    timeout: const Duration(seconds: 30),
  );
}

/// Fills one launcher field, dispatching on the control the launcher actually
/// rendered for the input's declared type rather than assuming a text field.
Future<void> _enterLauncherInput(
  WidgetTester tester,
  String inputId,
  String value,
) async {
  final field = find.byKey(PipelineLauncherScreen.fieldKey(inputId));
  if (field.evaluate().isEmpty) {
    throw StateError(
      'Launcher renders no control for declared input "$inputId" — the '
      'scenario trigger cannot be entered through the UI.',
    );
  }
  final widget = field.evaluate().first.widget;
  if (widget is TextField) {
    await tester.enterText(field, value);
    await tester.pump();
    return;
  }
  // Choice input: open the dropdown and pick the scenario's value from the
  // rendered menu.
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> _awaitMonitorDag(WidgetTester tester) async {
  try {
    await pumpUntil(
      tester,
      () => find.byType(DagNodeWidget).evaluate().isNotEmpty,
      description: 'the monitor DAG for the run the launcher just triggered',
      timeout: const Duration(seconds: 60),
    );
  } on TimeoutException {
    fail(
      'The monitor screen never rendered the DAG for the run the launcher '
      'triggered. On-screen text was: ${_visibleText(tester)}',
    );
  }
}

/// nodeId → rendered state for every DAG node currently on screen, for failure
/// diagnostics.
String _renderedDagStates(WidgetTester tester) => find
    .byType(DagNodeWidget)
    .evaluate()
    .map((e) => e.widget as DagNodeWidget)
    .map((w) => '${w.node.id}=${w.node.state.name}')
    .join(', ');

/// Every string the widget tree currently renders, for failure diagnostics.
String _visibleText(WidgetTester tester) => find
    .byType(Text)
    .evaluate()
    .map((e) => (e.widget as Text).data)
    .whereType<String>()
    .join(' | ');

/// The id of the run the launcher triggered: the one run the server now reports
/// that it did not report before the launch.
Future<String> _resolveTriggeredRunId({
  required LiveDevelopmentPipeline live,
  required String serverHttpUrl,
  required Set<String> runIdsBefore,
}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    final ids = await fetchRunIds(
      projectId: live.projectId,
      pipelineId: live.pipelineId,
      serverHttpUrl: serverHttpUrl,
    );
    final fresh = ids.where((id) => !runIdsBefore.contains(id)).toList();
    if (fresh.isNotEmpty) return fresh.first;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw TimeoutException(
    'The server recorded no new run after the launcher submitted the trigger.',
  );
}

/// Executes the scenario's post-trigger steps against the running app.
///
/// `hitl_send` stages the human's answer and `hitl_accept` submits it, matching
/// the UI's own two controls; a draftless input request collapses both onto the
/// single submit-and-resume Send button, which is what the demo's interactive
/// gates present.
Future<void> _driveScenarioSteps(
  WidgetTester tester,
  LoadedScenario scenario,
) async {
  final staged = <String, String>{};
  for (final step in scenario.testCase.steps) {
    switch (step) {
      case TriggerStep():
        break; // Already driven through the launcher.
      case WaitStateStep():
        await _waitForRenderedState(
          tester,
          node: step.node,
          state: step.state,
          timeout: Duration(seconds: step.timeoutSeconds),
          label: step.label,
        );
      case HitlSendStep():
        staged[step.node] = step.message;
      case HitlAcceptStep():
        await _answerHitlThroughUi(
          tester,
          node: step.node,
          message: staged.remove(step.node) ?? '',
          label: step.label,
        );
      case HitlChoiceStep():
        await _answerHitlThroughUi(
          tester,
          node: step.node,
          message: step.choice,
          label: step.label,
        );
      case AssertStateStep():
        await _assertRenderedState(
          tester,
          node: step.node,
          state: step.state,
          label: step.label,
        );
      case AssertOutputStep():
        // The scenario's `assert_output` checks raw script stdout, which the
        // supervision UI does not surface; the UI-observable equivalent is that
        // the node reached `completed` — the same proxy the server-API-adjacent
        // ScenarioDriver applies.
        await _assertRenderedState(
          tester,
          node: step.node,
          state: 'completed',
          label: step.label,
        );
      case WaitRunStateStep():
        await _waitForRenderedRunTermination(
          tester,
          timeout: Duration(seconds: step.timeoutSeconds),
        );
      case AssertVariableStep():
      case UnknownStep():
        break;
    }
  }
}

Future<void> _waitForRenderedState(
  WidgetTester tester, {
  required String node,
  required String state,
  required Duration timeout,
  required String label,
}) async {
  final expected = DagNodeState.fromJson(state);
  try {
    await pumpUntil(
      tester,
      () => renderedNodeState(tester, node) == expected,
      description: '$label (monitor screen renders "$node" as $expected)',
      timeout: timeout,
    );
  } on TimeoutException {
    fail(
      'Step "$label" failed: the monitor screen rendered node "$node" as '
      '${renderedNodeState(tester, node)}, expected $expected, after $timeout. '
      'Rendered DAG: ${_renderedDagStates(tester)}.',
    );
  }
}

/// Asserts what the monitor screen renders for [node], allowing the frame that
/// carries the state to land first.
///
/// The API-driven runner re-reads the run over the wire for each `assert_state`,
/// so its "now" is a fresh round trip. The monitor renders from asynchronous
/// server pushes instead, so an instantaneous read can race a transition the
/// server has already made — the settle window closes that gap without weakening
/// the assertion: a state that never becomes [state] still fails.
Future<void> _assertRenderedState(
  WidgetTester tester, {
  required String node,
  required String state,
  required String label,
}) async {
  final expected = DagNodeState.fromJson(state);
  try {
    await pumpUntil(
      tester,
      () => renderedNodeState(tester, node) == expected,
      description: label,
      timeout: _renderSettleTimeout,
    );
  } on TimeoutException {
    fail(
      'Step "$label" failed: the monitor screen rendered node "$node" as '
      '${renderedNodeState(tester, node)}, expected $expected. '
      'Rendered DAG: ${_renderedDagStates(tester)}.',
    );
  }
}

/// How long a rendered-state assertion waits for the push carrying the
/// transition to reach the widget tree.
const Duration _renderSettleTimeout = Duration(seconds: 30);

/// A run is terminal, as the app renders it, when every node that was never
/// executed has been repainted as `skipped` — a state the monitor derives only
/// once the run's status is terminal (REQ-UI-058 bug-009).
Future<void> _waitForRenderedRunTermination(
  WidgetTester tester, {
  required Duration timeout,
}) async {
  await pumpUntil(
    tester,
    () => find
        .byType(DagNodeWidget)
        .evaluate()
        .map((e) => (e.widget as DagNodeWidget).node.state)
        .every((state) => state != DagNodeState.idle),
    description:
        'the monitor screen to render the run as terminal '
        '(no node left idle)',
    timeout: timeout,
  );
}

/// Answers the HITL gate on [node] through the real widgets: select the node on
/// the monitor DAG, type into the thread's input, and submit with its own
/// control.
///
/// Retries a bounded number of times: the thread resolves the node-run id from
/// a `hitl.pending` push, and a submit issued before that lands is a silent
/// no-op by design.
Future<void> _answerHitlThroughUi(
  WidgetTester tester, {
  required String node,
  required String message,
  required String label,
}) async {
  const attempts = 3;
  for (var attempt = 1; attempt <= attempts; attempt++) {
    await tester.tap(find.byKey(DagNodeWidget.nodeKey(node)));
    await tester.pump();
    await pumpUntil(
      tester,
      () => find.byKey(NodeThreadView.inputFieldKey).evaluate().isNotEmpty,
      description: '$label (the node thread input for "$node")',
      timeout: const Duration(seconds: 30),
    );

    // An artifact approval keeps Send (iterate) and Accept (approve) apart; a
    // draftless input request collapses both onto Send.
    final acceptButton = find.byKey(NodeThreadView.acceptButtonKey);
    final isArtifactApproval = acceptButton.evaluate().isNotEmpty;

    if (message.isNotEmpty) {
      await tester.enterText(find.byKey(NodeThreadView.inputFieldKey), message);
      await tester.pump();
    }
    await tester.tap(find.byKey(NodeThreadView.sendButtonKey));
    await tester.pump();

    if (isArtifactApproval) {
      await pumpUntil(
        tester,
        () => acceptButton.evaluate().isNotEmpty,
        description: '$label (the Accept control for "$node")',
        timeout: const Duration(seconds: 15),
      );
      await tester.tap(acceptButton);
      await tester.pump();
    }

    try {
      await pumpUntil(
        tester,
        () {
          final state = renderedNodeState(tester, node);
          return state != null && state != DagNodeState.hitlNeeded;
        },
        description: '$label (node "$node" resuming past its HITL gate)',
        timeout: const Duration(seconds: 20),
      );
      return;
    } on TimeoutException {
      if (attempt == attempts) {
        final sendError = find.byKey(NodeThreadView.sendErrorKey).evaluate();
        fail(
          'Step "$label" failed: node "$node" stayed at its HITL gate after '
          '$attempts submit attempts through the UI. '
          'Rendered DAG: ${_renderedDagStates(tester)}. '
          'Thread send error: '
          '${sendError.isEmpty ? "(none)" : (sendError.first.widget as Text).data}.',
        );
      }
    }
  }
}
