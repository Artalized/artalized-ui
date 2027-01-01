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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../copy/node_kind_labels.dart';
import '../models/editor_pipeline.dart';
import '../models/node_overlay.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../shell/workbench_page_controller.dart';
import '../skills/skill_api_service.dart';
import '../test_runner/test_runner_api_service.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import 'editor_test_cases_panel.dart';
import 'node_property_panel.dart';
import 'pipeline_editor_api_service.dart' show ContractInfo;
import 'reference_suggestions.dart';

/// The editor's right panel, tabbed as Properties, Contract and Test cases
/// (REQ-UI-092 AC-001). Hosts a shared header (selected node name/type plus
/// delete) above the tab bar, and delegates the Properties/Contract tabs to
/// two [NodePropertyPanel] instances filtering the same per-node-kind field
/// list, and the Test cases tab to [EditorTestCasesPanel] -- which is
/// available even with no node selected, since test cases are a
/// pipeline-level, not a node-level, concept.
class EditorRightPanel extends StatefulWidget {
  const EditorRightPanel({
    super.key,
    required this.project,
    this.pipeline,
    this.selectedNode,
    required this.onUpdate,
    this.onDelete,
    this.onBrowseScript,
    this.onLoadModels,
    this.onLoadConfigKeys,
    this.onLoadContracts,
    this.skillWorkspacePath,
    this.referencedOutputs = const <String>{},
    this.nodeNamesById = const <String, String>{},
    this.upstreamAgentNodes = const <EditorNode>[],
    this.referenceSuggestions = const <ReferenceSuggestion>[],
    this.testRunnerApiService,
    this.width = 320,
    this.readOnly = false,
    this.selectedNodeOverlay,
  });

  final Project project;

  // REQ-UI-119: the project-overlay marker of [selectedNode], forwarded to the
  // Properties tab. Null when the overlay did not change the node.
  final NodeOverlay? selectedNodeOverlay;

  // REQ-UI-084 AC-004: the inspector column is user-resizable, so this
  // panel takes its width from the screen's persisted extent rather than
  // fixing it -- the default matches NodePropertyPanel's own.
  final double width;

  // REQ-UI-092 AC-002/AC-003: the registered pipeline the Test cases tab
  // lists/runs test cases for. Null for a pipeline that has not been saved
  // and registered yet -- the Test cases tab shows an explanatory
  // placeholder in that case, mirroring the toolbar Run button's own
  // save-first gate.
  final Pipeline? pipeline;

  // Null when no node is selected -- the Properties and Contract tabs then
  // show a "select a node" placeholder, while Test cases (pipeline-level)
  // stays fully usable.
  final EditorNode? selectedNode;

  final NodePropertyUpdate onUpdate;
  final VoidCallback? onDelete;
  final Future<String?> Function()? onBrowseScript;
  final Future<Map<String, String>> Function()? onLoadModels;
  final Future<Map<String, String>> Function()? onLoadConfigKeys;
  final Future<List<ContractInfo>> Function()? onLoadContracts;
  final String? skillWorkspacePath;
  final Set<String> referencedOutputs;
  final Map<String, String> nodeNamesById;
  final List<EditorNode> upstreamAgentNodes;

  // REQ-UI-067 AC-002/AC-004: forwarded verbatim to both [NodePropertyPanel]
  // instances (Properties and Contract tabs) so the audited reference fields
  // offer the same suggestion overlay regardless of which tab is active.
  final List<ReferenceSuggestion> referenceSuggestions;

  /// Override for tests; production creates the real WebSocket service.
  final TestRunnerApiService? testRunnerApiService;

  // REQ-UI-102 AC-1: when true, every field renders non-interactive
  // (`enabled: false`/`readOnly: true`) and the delete button is hidden --
  // the read-only document's whole editing surface, not only Save.
  final bool readOnly;

  static const panelKey = Key('editor-right-panel');
  static const headerKey = Key('editor-right-panel-header');
  static const tabBarKey = Key('editor-right-panel-tabs');
  static const propertiesTabKey = Key('editor-right-panel-tab-properties');
  static const contractTabKey = Key('editor-right-panel-tab-contract');
  static const testCasesTabKey = Key('editor-right-panel-tab-test-cases');
  static const noNodeSelectedKey = Key('editor-right-panel-no-node-selected');
  static const unsavedPipelineKey = Key('editor-right-panel-unsaved-pipeline');

  static const propertiesTabIndex = 0;
  static const contractTabIndex = 1;
  static const testCasesTabIndex = 2;

  @override
  State<EditorRightPanel> createState() => _EditorRightPanelState();
}

class _EditorRightPanelState extends State<EditorRightPanel>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: _consumeInitialIndex(),
    );
  }

  // REQ-UI-092 AC-001/AC-003: the panel defaults to Properties on node
  // selection; the sidebar's Test cases entry requests Test cases instead
  // (via `WorkbenchPageController.consumeEditorTabIndex`), and no node
  // selected also defaults to Test cases -- there is nothing to show under
  // Properties/Contract in that case.
  int _consumeInitialIndex() {
    final pipelineId = widget.pipeline?.id;
    if (pipelineId != null) {
      final requested = _workbenchTabController()?.consumeEditorTabIndex(pipelineId);
      if (requested != null) return requested;
    }
    return widget.selectedNode == null
        ? EditorRightPanel.testCasesTabIndex
        : EditorRightPanel.propertiesTabIndex;
  }

  WorkbenchPageController? _workbenchTabController() {
    try {
      return context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void didUpdateWidget(EditorRightPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A newly-arriving sidebar request (e.g. the user clicks "Test cases"
    // again while this tab is already open) should still switch tabs even
    // though this State instance already exists.
    final pipelineId = widget.pipeline?.id;
    if (pipelineId != null) {
      final requested = _workbenchTabController()?.consumeEditorTabIndex(pipelineId);
      if (requested != null) {
        _tabController.animateTo(requested);
        return;
      }
    }
    // REQ-UI-092 AC-001/AC-003: a node selection change re-defaults the tab
    // -- Properties when a node becomes selected, Test cases when the
    // selection is cleared -- without remounting (and losing) the Test
    // cases tab's in-flight run state on every canvas click.
    if (oldWidget.selectedNode?.id != widget.selectedNode?.id) {
      _tabController.animateTo(
        widget.selectedNode == null
            ? EditorRightPanel.testCasesTabIndex
            : EditorRightPanel.propertiesTabIndex,
      );
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.selectedNode;
    return Container(
      key: EditorRightPanel.panelKey,
      width: widget.width,
      decoration: BoxDecoration(
        color: context.tokens.colors.surface,
        border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // REQ-UI-102 AC-8: with nothing selected, the tab bar's own "Test
          // cases" label is the one heading -- a header row repeating that
          // same text on top of it stacked three "Test cases" labels
          // (header, tab, panel content) for no reason. Only a selected
          // node needs this header, to name the node and offer delete.
          if (node != null)
            Padding(
              key: EditorRightPanel.headerKey,
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      node.displayName,
                      style: Theme.of(context).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.onDelete != null && !widget.readOnly)
                    IconButton(
                      key: NodePropertyPanel.deleteButtonKey,
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: widget.onDelete,
                      tooltip: AppTooltips.editor.deleteNode,
                    ),
                ],
              ),
            ),
          if (node != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, 0),
              child: Text(
                // REQ-UI-098 AC-002/AC-003: the shared kind-label mapping,
                // sentence case -- this used to render the raw enum name
                // (e.g. `FANOUT`) upper-cased.
                nodeKindLabel(node.type, interactive: node.interactive ?? false),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          TabBar(
            key: EditorRightPanel.tabBarKey,
            controller: _tabController,
            // REQ-UI-102 AC-8: at the inspector's 240px minimum width, three
            // equally-divided tabs
            // clip their labels. Scrollable tabs, left-aligned, size each
            // tab to its label instead of dividing the available width.
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(key: EditorRightPanel.propertiesTabKey, text: 'Properties'),
              Tab(key: EditorRightPanel.contractTabKey, text: 'Contract'),
              Tab(key: EditorRightPanel.testCasesTabKey, text: 'Test cases'),
            ],
          ),
          // REQ-UI-092 AC-001: builds only the active tab's content rather
          // than a swipeable `TabBarView` -- the Properties/Contract tabs
          // both wrap a [NodePropertyPanel] carrying the same
          // [NodePropertyPanel.panelKey] (and field keys tests locate
          // directly, e.g. [NodePropertyPanel.nameFieldKey]); a `TabBarView`
          // builds every child eagerly, which would make two same-keyed
          // panels resolvable at once regardless of which tab is visible.
          Expanded(
            child: AnimatedBuilder(
              animation: _tabController,
              builder: (context, _) => switch (_tabController.index) {
                EditorRightPanel.contractTabIndex =>
                  _buildNodeSection(NodePropertySection.contract),
                EditorRightPanel.testCasesTabIndex => _buildTestCasesTab(),
                _ => _buildNodeSection(NodePropertySection.properties),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNodeSection(NodePropertySection section) {
    final node = widget.selectedNode;
    if (node == null) {
      return Center(
        key: EditorRightPanel.noNodeSelectedKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text(
            'Select a node to view its ${section == NodePropertySection.contract ? 'contract' : 'properties'}.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: NodePropertyPanel(
        // REQ-UI-084 task-09 hands this panel's geometry to its host, which
        // under REQ-UI-092 is this tabbed panel rather than the screen: fill
        // the resizable column instead of keeping the old fixed 320, which
        // would overflow the column at its 240px minimum extent.
        width: double.infinity,
        node: node,
        onUpdate: widget.onUpdate,
        onBrowseScript: widget.onBrowseScript,
        onLoadModels: widget.onLoadModels,
        onLoadConfigKeys: widget.onLoadConfigKeys,
        onLoadContracts: widget.onLoadContracts,
        skillWorkspacePath: widget.skillWorkspacePath,
        skillBinding: widget.pipeline == null
            ? null
            : SkillBinding(pipelineId: widget.pipeline!.id),
        referencedOutputs: widget.referencedOutputs,
        nodeNamesById: widget.nodeNamesById,
        upstreamAgentNodes: widget.upstreamAgentNodes,
        referenceSuggestions: widget.referenceSuggestions,
        section: section,
        showHeader: false,
        readOnly: widget.readOnly,
        overlay: widget.selectedNodeOverlay,
      ),
    );
  }

  Widget _buildTestCasesTab() {
    final pipeline = widget.pipeline;
    if (pipeline == null) {
      return Center(
        key: EditorRightPanel.unsavedPipelineKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text(
            'Save the pipeline to see its test cases.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: EditorTestCasesPanel(
        project: widget.project,
        pipeline: pipeline,
        apiService: widget.testRunnerApiService,
      ),
    );
  }
}
