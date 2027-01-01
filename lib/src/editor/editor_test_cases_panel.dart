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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../theme/app_tokens.dart';
import '../test_runner/test_case_model.dart';
import '../test_runner/test_runner_api_service.dart';
import '../test_runner/test_runner_controller.dart';
import '../widgets/error_notice.dart';

/// The most recent outcome of running one test case from [EditorTestCasesPanel]
/// during the current session (REQ-UI-092 AC-002: "last result" is
/// session-scoped, never persisted).
enum EditorTestCaseOutcome { pass, fail }

/// Test cases tab content of the pipeline editor's right panel
/// (REQ-UI-092 AC-002). Reuses [TestRunnerController] -- the same controller
/// that drove the now-removed standalone `TestRunnerDialog`
/// (REQ-PLATFORM-018, superseded by this in-editor surface) -- to list and
/// execute a pipeline's co-located test cases, rather than introducing a
/// second execution path.
///
/// Unlike that former dialog's single-case, phase-driven flow, this panel
/// lists every case at once with a per-row run action and a toolbar
/// "Run all" action; both drive the same [TestRunnerController.selectCase] /
/// [TestRunnerController.startRun] sequence, one case at a time, and this
/// widget tracks each case's most recent pass/fail outcome for display.
class EditorTestCasesPanel extends StatefulWidget {
  const EditorTestCasesPanel({
    super.key,
    required this.project,
    required this.pipeline,
    this.apiService,
    this.controller,
  });

  final Project project;
  final Pipeline pipeline;

  /// Override for tests; production creates the real WebSocket service.
  final TestRunnerApiService? apiService;

  /// Override for tests; production creates a fresh [TestRunnerController].
  final TestRunnerController? controller;

  static const panelKey = Key('editor-test-cases-panel');
  static const listKey = Key('editor-test-cases-list');
  static const runAllButtonKey = Key('editor-test-cases-run-all');
  static const agentToggleKey = Key('editor-test-cases-agent-toggle');
  static const emptyStateKey = Key('editor-test-cases-empty');
  static const errorStateKey = Key('editor-test-cases-error');
  static Key runRowKey(String filename) =>
      Key('editor-test-cases-run-row-$filename');
  static Key resultKey(String filename) =>
      Key('editor-test-cases-result-$filename');

  @override
  State<EditorTestCasesPanel> createState() => _EditorTestCasesPanelState();
}

class _EditorTestCasesPanelState extends State<EditorTestCasesPanel> {
  TestRunnerController? _controller;
  final Map<String, EditorTestCaseOutcome> _lastResults = {};
  String? _runningFilename;
  bool _runningAll = false;

  // Set when this widget was mounted without the app-level providers
  // ([TestRunnerApiService]/[ServerConfig]/[AuthController]) this panel
  // needs to build a real controller -- narrower test harnesses that mount
  // `PipelineEditorScreen` standalone (e.g. `workbench_tab_host_test.dart`)
  // never wire those, and the Test cases tab can be the default tab with no
  // node selected, so it must degrade to an explanatory message rather than
  // throwing a `ProviderNotFoundException`.
  bool _missingProviders = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  void _init() {
    if (!mounted) return;
    TestRunnerController controller;
    try {
      controller = widget.controller ?? _buildController();
    } on ProviderNotFoundException {
      setState(() => _missingProviders = true);
      return;
    }
    setState(() => _controller = controller);
    controller.addListener(_onControllerChanged);
    // A failed WebSocket upgrade (no live server, or a test harness that
    // never wires a test-runner mock) can surface as a zone error rather
    // than an exception `TestRunnerController.initialize()`'s own try/catch
    // observes -- the failure fires from inside the channel adapter's
    // internal completer before anything is listening for it yet.
    // `runZonedGuarded` is the only mechanism that intercepts that class of
    // error; without it, opening this tab (which happens by default with no
    // node selected) would crash the whole widget tree rather than leave
    // the controller in its already-handled error state.
    runZonedGuarded(controller.initialize, (error, stack) {});
  }

  TestRunnerController _buildController() {
    final apiService = widget.apiService ?? context.read<TestRunnerApiService>();
    return TestRunnerController(
      project: widget.project,
      pipeline: widget.pipeline,
      apiService: apiService,
      serverConfig: context.read<ServerConfig>(),
      authController: context.read<AuthController>(),
    );
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_onControllerChanged);
    // Only dispose a controller this widget created -- an injected test
    // override is owned by its caller.
    if (widget.controller == null) {
      _controller?.dispose();
    }
    super.dispose();
  }

  // Runs a single case and records its pass/fail outcome. A case "passes"
  // when every executed step reports pass (skipped steps only occur after a
  // failure, so their presence alongside an all-pass prefix cannot happen).
  Future<void> _runCase(TestCaseSummary summary) async {
    final controller = _controller;
    if (controller == null || controller.phase == TestRunnerPhase.running) {
      return;
    }
    setState(() => _runningFilename = summary.filename);
    controller.selectCase(summary);
    await controller.startRun();
    if (!mounted) return;
    final passed = controller.stepResults.isNotEmpty &&
        controller.stepResults.every((r) => r.status == TestStepStatus.pass);
    setState(() {
      _lastResults[summary.filename] =
          passed ? EditorTestCaseOutcome.pass : EditorTestCaseOutcome.fail;
      _runningFilename = null;
    });
  }

  // REQ-UI-092 AC-002: "run all" executes every listed case sequentially,
  // reusing [_runCase] per case so mock/real agent selection
  // ([TestRunnerController.useMockAgent]) applies uniformly.
  Future<void> _runAll() async {
    final controller = _controller;
    if (controller == null || _runningAll) return;
    setState(() => _runningAll = true);
    for (final summary in controller.testCases) {
      if (!mounted) return;
      await _runCase(summary);
    }
    if (mounted) setState(() => _runningAll = false);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Container(
      key: EditorTestCasesPanel.panelKey,
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: _missingProviders
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.lg),
                child: Text('Test cases are unavailable in this context.'),
              ),
            )
          : controller == null
              ? const Center(child: CircularProgressIndicator())
              : _buildBody(context, controller),
    );
  }

  Widget _buildBody(BuildContext context, TestRunnerController controller) {
    if (controller.phase == TestRunnerPhase.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.error != null && controller.testCases.isEmpty) {
      return Center(
        key: EditorTestCasesPanel.errorStateKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ErrorNotice(
            message: 'Could not load test cases.',
            onRetry: controller.initialize,
            details: controller.error,
          ),
        ),
      );
    }
    if (controller.testCases.isEmpty) {
      return const Center(
        key: EditorTestCasesPanel.emptyStateKey,
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.lg),
          child: Text('No test cases found for this pipeline.'),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final tokens = context.tokens;
    final busy = controller.phase == TestRunnerPhase.running || _runningAll;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SegmentedButton<bool>(
                key: EditorTestCasesPanel.agentToggleKey,
                segments: const [
                  ButtonSegment(value: true, label: Text('Mock')),
                  ButtonSegment(value: false, label: Text('Real')),
                ],
                selected: {controller.useMockAgent},
                onSelectionChanged: busy
                    ? null
                    : (selection) =>
                        controller.setUseMockAgent(selection.first),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: EditorTestCasesPanel.runAllButtonKey,
              icon: _runningAll
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.playlist_play, size: 18),
              label: const Text('Run all'),
              onPressed: busy ? null : () => unawaited(_runAll()),
            ),
          ],
        ),
        const Divider(height: 16),
        Expanded(
          child: ListView.builder(
            key: EditorTestCasesPanel.listKey,
            itemCount: controller.testCases.length,
            itemBuilder: (context, index) {
              final summary = controller.testCases[index];
              final outcome = _lastResults[summary.filename];
              final isRunning = _runningFilename == summary.filename;
              return ListTile(
                dense: true,
                title: Text(summary.name),
                subtitle:
                    summary.description.isNotEmpty ? Text(summary.description) : null,
                leading: _resultIcon(scheme, tokens, summary.filename, outcome, isRunning),
                trailing: IconButton(
                  key: EditorTestCasesPanel.runRowKey(summary.filename),
                  icon: const Icon(Icons.play_arrow),
                  tooltip: 'Run this case',
                  onPressed: busy ? null : () => unawaited(_runCase(summary)),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _resultIcon(
    ColorScheme scheme,
    AppTokens tokens,
    String filename,
    EditorTestCaseOutcome? outcome,
    bool isRunning,
  ) {
    if (isRunning) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return switch (outcome) {
      EditorTestCaseOutcome.pass => Icon(
          Icons.check_circle,
          color: tokens.status.succeeded,
          key: EditorTestCasesPanel.resultKey(filename),
        ),
      EditorTestCaseOutcome.fail => Icon(
          Icons.cancel,
          color: scheme.error,
          key: EditorTestCasesPanel.resultKey(filename),
        ),
      null => Icon(Icons.radio_button_unchecked, color: scheme.outline),
    };
  }
}
