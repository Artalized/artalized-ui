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

import '../copy/copy_format.dart';
import '../copy/node_kind_labels.dart';
import '../copy/status_labels.dart';
import '../models/dag_snapshot.dart';
import '../shortcuts/app_shortcuts.dart';

/// Single shared source of tooltip wording for the whole app.
///
/// Every hover-tooltip string used across the login, projects, pipeline
/// overview, editor, and run monitor screens (plus the shared canvas/node
/// widgets they compose) is defined exactly once here, grouped into one
/// section per screen or component. Call sites reference these getters
/// instead of inlining string literals, so wording stays consistent and each
/// section is independently testable.
abstract final class AppTooltips {
  const AppTooltips._();

  static const login = LoginTooltips._();
  static const projects = ProjectsTooltips._();
  static const people = PeopleTooltips._();
  static const overview = OverviewTooltips._();
  static const editor = EditorTooltips._();
  static const canvas = CanvasTooltips._();
  static const monitor = MonitorTooltips._();
  static const incidents = IncidentsTooltips._();
  static const propertiesPanel = PropertiesPanelTooltips._();
  static const shortcuts = ShortcutsSheetTooltips._();
  static const shell = ShellTooltips._();

  /// REQ-UI-100 AC-007: whether keyboard-shortcut hints are appended to
  /// tooltips. [AppKeyHints] flips this off at compact (phone) width, where
  /// there is no hardware keyboard to act on them. The getters below are
  /// context-free, so the width-dependent switch lives here once instead of
  /// at every call site.
  static bool showKeyHints = true;

  /// [base] followed by its shortcut [label] in parentheses and a closing
  /// [terminator], or just [base] plus the terminator when key hints are off.
  static String hinted(String base, String label, {String terminator = '.'}) =>
      showKeyHints ? '$base ($label)$terminator' : '$base$terminator';
}

/// Tooltips for the login screen.
class LoginTooltips {
  const LoginTooltips._();

  String get signIn =>
      'Sign in with your Google account to access your Artalized projects '
      'and pipelines.';
  String get continueLocally =>
      'Open the Artalized server on this computer without an account.';
  String get scanToConnect =>
      'Scan a QR code shown by your Artalized server to set its address.';
}

/// Tooltips for project management: the no-project workbench, the shared
/// project menu, and the add, rename and remove dialogs.
class ProjectsTooltips {
  const ProjectsTooltips._();

  String get settings => 'Open app settings.';
  String get signOut => 'Sign out of your Artalized account.';
  String get addProject => 'Register a new project workspace.';
  String get browseWorkspacePath =>
      'Choose the workspace folder from a file picker instead of typing '
      'the path.';
  String get createProject =>
      'Create the project and register any pipelines its packs declare.';
  String get cancelCreateProject =>
      'Close this dialog without creating a project.';
  String get untrackedOption =>
      'Add .artalized/ to this repository\'s local git exclude file so it '
      'stays out of version control. Cannot be changed after creation.';
  String get externalConfigRoot =>
      'Keep this project\'s configuration in a directory outside the repository, '
      'so no .artalized/ folder appears in it. Cannot be changed after creation.';
  String get renameProject => 'Rename this project.';
  String get confirmRenameProject => 'Save the new project name.';
  String get cancelRenameProject =>
      'Close this dialog without renaming the project.';
  String get removeProject =>
      'Remove this project from Artalized. The workspace folder and its files '
      'on disk are not deleted.';
  String get confirmRemoveProject =>
      'Deregister the project and revoke its allowlist and pipeline '
      'registrations.';
  String get cancelRemoveProject =>
      'Close this dialog without removing the project.';
}

/// Tooltips for the People page.
class PeopleTooltips {
  const PeopleTooltips._();

  String get refresh => 'Read the list from the server again.';
  String actions(String email) => 'Sign out or remove $email.';
  String ignore(String email) =>
      'Take $email off this list. They still cannot sign in.';
}

/// Tooltips for the per-project pipeline overview screen.
class OverviewTooltips {
  const OverviewTooltips._();

  String get sortAlphabetically => 'Sort pipelines alphabetically by name.';
  String get sortManually =>
      'Switch to manual ordering — drag pipelines to reorder them.';
  String get showNonInvocable =>
      'Show pipelines that cannot be triggered manually.';
  String get hideNonInvocable =>
      'Hide pipelines that cannot be triggered manually.';
  String get runPipeline => 'Open the launcher to run this pipeline.';
  String get runPipelineDisabled =>
      'This pipeline is not user-invocable and cannot be run manually.';
  String get packBadge =>
      'The workflow pack that registered this pipeline.';
  String get personalBadge =>
      'This pipeline comes from your personal pack source and is available '
      'in every project.';
  String get openPacks =>
      'Open the workflow packs screen to install, list, or remove packs.';
  // REQ-UI-070: the AppBar nav entry into the cross-run incidents backlog.
  String get openIncidents =>
      'Open the incidents backlog to review and resolve failures across '
      'every run and pipeline in this workspace.';
  // REQ-UI-062: the overflow-menu entry that opens the worktree picker.
  String get openInEditor =>
      "Open one of this project's git worktrees in the configured editor.";

  /// Explanation for the last-run status badge on an available-pipeline
  /// tile. `status` is the server-reported pipeline status.
  String lastRunStatus(String status) => switch (status) {
        'running' => 'Currently running',
        'retrying' => 'Retrying after a failure',
        'registered' => 'Not run yet',
        _ => 'Last run: ${runStatusLabel(status).toLowerCase()}',
      };
}

/// Tooltips for the pipeline editor screen chrome (app bar and dialogs).
class EditorTooltips {
  const EditorTooltips._();

  String get toggleToYaml => 'Switch to the raw YAML editor view.';
  String get toggleToCanvas => 'Switch to the visual canvas view.';
  String get addNode => 'Add a new node to the canvas.';
  // REQ-UI-102 AC-8: Add node is reachable from the YAML view too; these
  // cover its two disabled reasons there (a read-only document, or YAML
  // that does not currently parse).
  String get addNodeDisabledReadOnly => 'This pipeline is read-only.';
  String get addNodeDisabledParseError =>
      'Fix the parse error before adding a node.';
  String get undo => AppTooltips.hinted('Undo the last edit', 'Ctrl/Cmd+Z');
  String get redo => AppTooltips.hinted(
    'Redo the last undone edit',
    'Ctrl/Cmd+Shift+Z, Ctrl+Y',
  );
  String get pipelineSettings => 'Open pipeline-level settings.';
  String get save => AppTooltips.hinted(
    'Save the pipeline',
    AppShortcuts.editor.save.displayLabel,
  );
  String get saveDisabled => 'Fix the parse error before saving.';
  String get deleteNode => 'Remove this node from the pipeline.';
  String get resetLayout =>
      'Unpin every manually-positioned node and re-run automatic layout.';
  String get autoStart =>
      'When enabled, the server activates this pipeline immediately after '
      'registration and re-activates it on server restart.';
  String get closeDialog => 'Close this dialog.';
  String get cancelDialog => 'Close this dialog without making changes.';
  String get discardChanges =>
      'Leave without saving — unsaved edits are lost.';
  String get saveAndExit => 'Save the pipeline, then leave the editor.';
  String get saveAndRun => 'Save the pipeline, then start a run.';
  String get pickNodeType => 'Cancel adding a node.';
  String get browseUp => 'Go up to the parent folder.';
  String get expandAdditionalContext =>
      'Open Additional Context in a larger, resizable editor.';
  String get removeFanOutItem => 'Remove this item from the list.';
  String get configureOutputs =>
      'Declare named outputs this script node exposes to downstream nodes.';
  String get removeOutputs =>
      'Remove the outputs configuration from this node.';
  String get addOutputRow => 'Add another named output.';
  String get removeOutputRow => 'Remove this output.';
  // REQ-PIPELINE-071 AC-011: on-demand stub run, reachable from the editor
  // on the same terms as the CLI's `stub-run` subcommand and the CI
  // enumeration gate.
  String get stubRun =>
      'Run every declared path against stubbed node outputs.';
  String get stubRunDisabled => 'Save the pipeline before running a stub run.';
  String get dismissCopyOffer => 'Dismiss — leave the pack pipeline unchanged.';
  String get confirmOverwrite =>
      'Replace the existing workspace pipeline with this copy.';

  String activeRun(int count) =>
      count == 1 ? 'Go to active run' : 'Pick active run';
  String copyIntoWorkspace(String target) =>
      'Copy this pipeline to $target and continue editing the copy.';

  /// The Run button's tooltip: the disabled reason when present, otherwise
  /// the plain explanation of what the button does.
  String runPipeline(String? disabledReason) =>
      disabledReason ?? 'Run this pipeline.';
}

/// Tooltips for the shared DAG canvas/node widgets used by both the editor
/// and the run monitor's canvas renderer.
class CanvasTooltips {
  const CanvasTooltips._();

  String get zoomIn =>
      AppTooltips.hinted('Zoom in', 'Ctrl++', terminator: '');
  String get zoomOut =>
      AppTooltips.hinted('Zoom out', 'Ctrl+-', terminator: '');
  String get resetZoom =>
      AppTooltips.hinted('Reset zoom to 100%', 'Ctrl+0', terminator: '');
  // REQ-UI-083 AC-001: the canvas renderer's fourth zoom-controls affordance.
  String get fitToView => AppTooltips.hinted(
    'Fit the whole diagram to the viewport',
    AppShortcuts.canvas.fitToView.displayLabel,
  );
  // REQ-UI-083 AC-001: the canvas renderer's minimap overlay.
  String get minimap =>
      'Overview of the full diagram. Click or drag to navigate; the outlined '
      'box shows the area currently visible in the viewport.';
  // REQ-UI-131: groups and folded skipped nodes in the run monitor.
  String get openGroup => 'Show the nodes of this group.';
  String get closeGroup => 'Close this group.';
  String get showSkippedNodes => 'Show skipped nodes';
  String get foldSkippedNodes => 'Fold skipped nodes into a count';
  String get removeEdge => 'Remove this connection.';
  String get humanInputRequired =>
      'This node pauses the run and waits for human input.';
  String get dynamicFanOut =>
      'Dynamic fan-out — branches spawned at runtime.';
  // REQ-UI-078 AC-001: the recovered-node badge on a completed node's card.
  String get recoveredByWatchdog =>
      'Recovered by Agent Watchdog — this node failed and was repaired '
      'automatically.';
  // REQ-UI-078 AC-003: the badge on a failed node whose incident carries a
  // genuine Agent Watchdog recovery attempt.
  String get watchdogAttemptedRecovery =>
      'Agent Watchdog attempted recovery, but the run still failed.';
  // REQ-UI-114: the marker on a node the Agent Watchdog is recovering now.
  String watchdogRecovering(String binding) =>
      'Agent Watchdog is recovering this failed node '
      '(${binding == 'pipeline' ? 'repair pipeline' : 'recovery skill'}).';

  /// Explains a `when`-gated node's condition badge.
  String conditionalBadge(String condition) => 'Conditional: $condition';

  // REQ-EXTENSION-026: deterministic per-edge condition (an object-form
  // `input:` value's `when` clause) and bounded retry.
  String edgeCondition(String condition) =>
      'This edge only fires when $condition; otherwise it is suppressed '
      'like a failed `when` gate.';
  // [maxRetries] is the YAML `retry.max_attempts` value, which counts
  // ADDITIONAL attempts beyond the first, so the wording says "retries up to
  // N times" rather than "N attempts".
  String retryBadge(int maxRetries, String from) =>
      // REQ-UI-098 AC-004: no '(s)' plural hack.
      'Retries up to ${countLabel(maxRetries, 'time')}, re-entering at '
      '"$from" on the declared condition.';

  // REQ-BUG-041: the run monitor's edges. [maxRetries] is null while the run
  // has not resolved a budget taken from [setting].
  String conditionalEdge(String? condition) => condition == null
      ? 'This edge only fires under a condition.'
      : edgeCondition(condition);
  String retryEdge(
    String from, {
    int? maxRetries,
    RetryBudgetSetting? setting,
  }) {
    if (maxRetries != null) return retryBadge(maxRetries, from);
    final limit = switch (setting) {
      null => '',
      RetryBudgetSetting(offset: 0) => ' up to the setting "${setting.setting}"',
      RetryBudgetSetting(:final offset) =>
        ' up to the setting "${setting.setting}" '
            '${offset < 0 ? 'minus' : 'plus'} ${offset.abs()}',
    };
    return 'Retries$limit, re-entering at "$from" on the declared condition.';
  }

  /// Explains what a node's kind badge means. The label prefix always
  /// matches [nodeKindLabel] (REQ-UI-098 AC-002) so this tooltip never
  /// disagrees with the kind label shown on the node card itself. Pass
  /// [interactive] to match an interactive agent/script node's "Interactive
  /// agent"/"Interactive script" card label (bug-005 fix).
  String kindTooltip(DagNodeKind kind, {bool interactive = false}) {
    final label = nodeKindLabel(kind, interactive: interactive);
    final description = switch (kind) {
      DagNodeKind.start => 'manual trigger entry',
      DagNodeKind.watch => 'activatable watchdog',
      DagNodeKind.agent => 'AI-backed stage',
      DagNodeKind.script => 'deterministic step',
      DagNodeKind.agentRouter => 'AI-chosen branch',
      DagNodeKind.hitl => 'human-in-the-loop gate',
      DagNodeKind.fanOut =>
        'structural splitter (no user code runs here)',
      DagNodeKind.merge => 'synchronisation barrier',
      DagNodeKind.pipeline => 'nested sub-pipeline',
      DagNodeKind.review =>
        'human approve/reject gate on a producer node\'s output',
    };
    return '$label — $description';
  }
}

/// Tooltips for the run monitor screen.
class MonitorTooltips {
  const MonitorTooltips._();

  String get editPipeline => AppTooltips.hinted(
    'Open this pipeline in the editor',
    AppShortcuts.monitor.editPipeline.displayLabel,
  );
  // REQ-PIPELINE-123: the patch integration chip on a recovered node.
  String get patchIntegration =>
      'The patch integration pipeline the Agent Watchdog hands this '
      "node's proven repair to.";
  String get pipelineAudit =>
      'Audit this pipeline over its recorded runs, at no cost.';
  String get runTestCases => 'Run the declared test cases for this pipeline.';
  String get chatThreads => 'Open the All threads pane.';
  // REQ-UI-125 AC-004: the desktop node inspector's collapse control and the
  // edge bar that brings it back.
  String get collapseInspector =>
      'Collapse the node inspector so the graph gets the full width.';
  String get expandInspector => 'Show the node inspector again.';
  String get switchToListRenderer => 'Switch to list renderer';
  String get switchToCanvasRenderer => 'Switch to canvas renderer';
  String get runSelector => 'Choose which run of this pipeline to view.';
  String get controlRun => 'Open the launcher to start a new run.';
  // A pipeline that is not user-invocable is started by the feature that owns
  // it with that feature's inputs, so the monitor offers no Run/Restart.
  String get controlRunNotInvocable =>
      'This pipeline is not user-invocable, so it cannot be run or restarted '
      'from here. It starts from the feature that uses it: the AI fix helper '
      "starts from Ask AI helper on the pipeline editor's error banner.";
  // REQ-UI-083 AC-005: Stop is now a real action (`runs.cancel`) -- see
  // `MonitorRunControls`.
  String get controlStop => 'Cancel this run.';
  // REQ-SERVER-037: Pause/Resume are real actions (`runs.pause`/
  // `runs.resume`) -- see `MonitorRunControls`.
  String get controlPause => 'Pause this run.';
  String get controlResume => 'Resume this run.';
  String get copyPath => 'Copy the full path to the clipboard.';
  String get openInEditor => 'Open this file in your local editor.';
  String get openPromptFile => 'View this prompt file.';
  String get closeDialog => 'Close this dialog.';

  String expandValue(bool expanded) => expanded
      ? 'Collapse this value back to its truncated preview.'
      : 'Show this value in full instead of the truncated preview.';
  String get viewRawValue => 'Open this value in a scrollable dialog.';
  String get resolveIncident => 'Mark this incident as resolved.';
}

/// Tooltips for the cross-run incidents backlog view (REQ-UI-070).
class IncidentsTooltips {
  const IncidentsTooltips._();

  String get includeResolvedToggle =>
      'Include resolved incidents in the list. Off by default, showing only '
      'open incidents.';
  String get pipelineFilter =>
      'Filter the list to incidents from a single pipeline.';
  String get clearPipelineFilter => 'Show incidents from every pipeline.';
  String get clearAll =>
      'Close every open incident in this list. An incident also closes by '
      'itself when its step succeeds in a later run.';
  String get openRow =>
      "Go to this incident's failing node in the run monitor.";
}

/// Tooltips for the pipeline editor's node property panel fields.
///
/// Covers Name, Input, Contract, Prompt, Model, Additional Context,
/// Interactive, and the Workflow pack / Inline prompt mode switch, per the
/// requirement's enumerated field list. The panel no longer renders a
/// dedicated "ID" row (superseded by REQ-UI-028, which folds node-id
/// addressing into the Input field's `<node-id>.<channel>` reference
/// syntax) — [input] explains that addressing, covering the "ID" concept in
/// its place. See the requirement's Amendments section for the full
/// rationale.
class PropertiesPanelTooltips {
  const PropertiesPanelTooltips._();

  String get name =>
      'A friendly display name for this node. Purely cosmetic — it does not '
      'affect how other nodes reference this one.';
  String get group =>
      'The group this node is drawn in on the run monitor. Nodes with the '
      'same group name fold into one. It does not change how the run '
      'executes.';
  String get input =>
      'The upstream output this node consumes, written as '
      '<node-id>.<channel> (e.g. build.default). The node-id is the '
      "pipeline's short identifier for the source node, not this node's "
      'display name.';
  String get contract =>
      'Binds this node to one workflow, selected by its contract from an '
      'installed pack.';
  String get prompt =>
      'The instructions given to the agent directly in the pipeline, '
      'instead of resolving them from a workflow-pack contract. Supports '
      r'${...} references, resolved at runtime.';
  String get model =>
      'The model alias this agent node runs against, configured in '
      '.artalized/config.json.';
  String get additionalContext =>
      'Extra context text passed to the node at runtime, alongside its '
      'normal input.';
  String get interactive =>
      "Pauses for human input via the engine's interactive dialogue "
      'channel instead of running to completion unattended.';
  String get contractMode =>
      'Bind this agent node to a contract resolved from an installed '
      'workflow pack.';
  String get promptTextMode =>
      "Carry this agent node's instructions directly in the pipeline, "
      'with no workflow pack involved.';
  String get promptFileMode =>
      "Read this agent node's instructions from a file; its contents "
      'are used verbatim as the prompt each time the node runs.';
}

/// Tooltips for the REQ-UI-085 Shift+? keyboard-shortcuts sheet.
/// REQ-UI-097 AC-002: tooltips (and, through them, semantic labels) for the
/// icon-only controls of the workbench shell chrome. Shortcut hints render
/// the platform modifier, so they read Cmd on macOS and Ctrl elsewhere.
class ShellTooltips {
  const ShellTooltips._();

  String get collapseSidebar => AppTooltips.hinted(
    'Collapse the sidebar',
    AppShortcuts.global.toggleSidebar.displayLabel,
  );

  String get newPipeline => 'New pipeline.';

  String get moreActions => 'More actions.';
}

class ShortcutsSheetTooltips {
  const ShortcutsSheetTooltips._();

  String get close => AppTooltips.hinted(
    'Close the keyboard shortcuts list',
    AppShortcuts.launcher.cancel.displayLabel,
  );
}
