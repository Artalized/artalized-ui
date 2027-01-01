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

import '../copy/copy_format.dart';
import '../copy/node_kind_labels.dart';
import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';
import '../models/node_overlay.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/overlay_marker.dart';
import 'outputs_section.dart';
import 'pipeline_editor_api_service.dart' show ContractInfo;
import 'pipeline_yaml_parser.dart' show scriptWithContextRemovedMessage;
import '../scripts/script_api_service.dart';
import '../scripts/script_reference.dart';
import '../scripts/script_viewer_screen.dart';
import '../skills/skill_api_service.dart';
import '../skills/skill_editor_screen.dart';
import 'reference_autocomplete_field.dart';
import 'reference_suggestions.dart';
import 'when_expression.dart';

// REQ-UI-048 AC-005: signature for the property-panel update callback.
// The optional [coalesceKey] tags rapid same-field bursts so the
// controller's command stack collapses them into a single undo entry.
typedef NodePropertyUpdate = void Function(
  EditorNode updated, {
  String? coalesceKey,
});

// REQ-UI-092 AC-001: which slice of a node's fields this panel instance
// renders -- the editor's right panel hosts two [NodePropertyPanel]
// instances under the Properties and Contract tabs ([EditorRightPanel]),
// each filtering the same [_fieldsForType] output by
// [NodePropertyPanel.contractFieldMarkerKey] rather than duplicating the
// per-node-kind field construction. [all] (the default) renders every
// field unfiltered -- the pre-REQ-UI-092 shape -- so every caller that
// mounts this widget directly without an opinion on tabs (every existing
// unit test) keeps seeing the full field set.
enum NodePropertySection { all, properties, contract }

// Slide-in panel for editing a single node's type-specific properties (AC-003).
class NodePropertyPanel extends StatefulWidget {
  const NodePropertyPanel({
    super.key,
    required this.node,
    required this.onUpdate,
    this.onDelete,
    this.onBrowseScript,
    this.onLoadModels,
    this.onLoadConfigKeys,
    this.onLoadContracts,
    this.skillWorkspacePath,
    this.skillBinding,
    this.referencedOutputs = const <String>{},
    this.nodeNamesById = const <String, String>{},
    this.width = 320,
    this.upstreamAgentNodes = const <EditorNode>[],
    this.section = NodePropertySection.all,
    this.showHeader = true,
    this.referenceSuggestions = const <ReferenceSuggestion>[],
    this.readOnly = false,
    this.overlay,
  });

  final EditorNode node;

  // REQ-UI-119: the marker of a node the project's overlay changed -- the
  // overlay file, the entry that set each value and the base beside the
  // effective value. Read-only display data from the server, deliberately not a
  // field of [EditorNode]: the editor never saves it.
  final NodeOverlay? overlay;

  // REQ-UI-084 task-09: the host screen now owns this panel's geometry (a
  // ResizableSplitter sits immediately left of it) rather than this widget
  // hard-coding its own width. Defaults to the pre-task-09 fixed width so
  // every other call site (widget tests, monitor-adjacent screens) keeps
  // working unchanged.
  final double width;
  final NodePropertyUpdate onUpdate;
  final VoidCallback? onDelete;

  // REQ-UI-092 AC-001: which fields this instance renders -- the non-contract
  // fields (default) or only the contract-related field, filtered from the
  // same [_fieldsForType] output via [contractFieldMarkerKey].
  final NodePropertySection section;

  // REQ-UI-092 AC-001: when false, suppresses this panel's own name/type/
  // delete header row -- used when [EditorRightPanel] renders a single
  // shared header above its tab bar instead.
  final bool showHeader;

  // REQ-UI-102 AC-1: when true, every field renders non-interactive and the
  // delete button is hidden. Fields render through many different widget
  // types (text, dropdown, switch, reference autocomplete), so this is
  // enforced structurally with a single `AbsorbPointer` around the fields
  // column in [build] rather than threading `enabled: false` through each
  // one individually.
  final bool readOnly;

  // REQ-UI-022 AC-001: If provided, a "Pick file..." button is shown next to
  // the script field. The callback opens the workspace file browser dialog and
  // returns the chosen workspace-relative path, or null if cancelled.
  final Future<String?> Function()? onBrowseScript;

  // REQ-UI-026 AC-001/AC-004: when provided, the model field for agent nodes
  // is rendered as a dropdown populated from the returned keys. Called on
  // panel open and whenever the active node changes. Returns an empty map when
  // the config file is missing or has no `models` section.
  final Future<Map<String, String>> Function()? onLoadModels;

  // REQ-UI-042: when provided, the Conditional execution section's key dropdown
  // is populated from the returned map of gateable config keys → detected type
  // (`boolean` | `number` | `string`). Called on panel open and whenever the
  // active node changes. Returns an empty map when config.json is missing or
  // declares no scalar keys, driving the disabled/empty-state hint.
  final Future<Map<String, String>> Function()? onLoadConfigKeys;

  // REQ-UI-068 AC-001: when provided, the Contract field renders as a
  // filterable dropdown populated from the returned list instead of a plain
  // free-text field. Called on panel open and whenever the active node
  // changes, mirroring [onLoadModels]. When absent (e.g. tests that do not
  // wire it), the field behaves exactly as before -- a plain free-text
  // field with no dropdown and no unknown-contract warning.
  final Future<List<ContractInfo>> Function()? onLoadContracts;

  // REQ-UI-109: workspace the 'Open skill' action reads the contract's
  // context.md from. Absent hides the action.
  final String? skillWorkspacePath;

  // REQ-UI-117: the pipeline the contract resolves through to its skill. Absent
  // (an unsaved pipeline) opens the contract as a plain reference.
  final SkillBinding? skillBinding;

  // REQ-UI-023 AC-004: output names referenced by downstream input fields.
  // Forwarded to the outputs section so removing a referenced output is
  // blocked with an inline error. Defaults to empty so widget tests that
  // exercise other affordances do not have to thread this parameter.
  final Set<String> referencedOutputs;

  // REQ-UI-028 AC-003: uuid → node-id (mapKey) lookup for every node in the
  // pipeline. The Input field stores its value as `<uuid>.<channel>`
  // internally (canonical form the canvas uses to resolve edges) but renders
  // as `<node-id>.<channel>` — the fully-qualified reference a user types in
  // `${nodes.<id>.<channel>}`, and the surface on which a node's short id stays
  // discoverable now that the panel renders no ID row. Editing is
  // bidirectional — a typed node-id maps back to the uuid on save; an
  // unrecognised prefix passes through verbatim so power users can still paste
  // raw uuids when needed. Defaults to empty so widget tests that do not
  // exercise the Input field can omit it.
  final Map<String, String> nodeNamesById;

  // REQ-PIPELINE-078 AC-006 / REQ-PIPELINE-079 AC-007: this declaring node's
  // valid upstream agent nodes, computed by the controller from the editor's
  // own graph model (PipelineEditorController.validBaseSessionNodesFor).
  // Drives the base-session "specific" dropdown's contents for both an
  // agent's shared-context chain and a pipeline node's cross-boundary
  // handoff; empty disables that choice rather than presenting an empty
  // dropdown.
  final List<EditorNode> upstreamAgentNodes;

  // REQ-UI-067 AC-002: the full, unfiltered reference-suggestion list for the
  // node currently being edited — built once by [buildReferenceSuggestions]
  // at the call site (`pipeline_editor_screen.dart`), which owns the
  // controller's node/edge/variable graph, and handed down as a plain list
  // so this panel stays a presentation widget. Defaults to empty so every
  // existing widget test that constructs the panel without wiring this
  // keeps compiling, with the audited fields simply offering no overlay.
  final List<ReferenceSuggestion> referenceSuggestions;

  static const panelKey = Key('node-property-panel');
  static const deleteButtonKey = Key('node-property-delete');
  static const nameFieldKey = Key('node-property-name');
  static const browseScriptKey = Key('node-property-browse-script');
  // REQ-UI-026: keys for the model dropdown and its disabled-hint.
  static const modelDropdownKey = Key('node-property-model-dropdown');
  static const modelDisabledHintKey = Key('node-property-model-disabled-hint');
  // REQ-UI-042: keys for the Conditional execution section controls.
  static const conditionalSectionKey = Key('node-property-conditional-section');
  // REQ-EXTENSION-026: keys for the bounded-retry field group.
  static const retrySectionKey = Key('node-property-retry-section');
  static const retryMaxAttemptsFieldKey = Key('node-property-retry-max-attempts');
  static const retryFromFieldKey = Key('node-property-retry-from');
  static const retryWhenFieldKey = Key('node-property-retry-when');
  static const retryIncompleteWarningKey =
      Key('node-property-retry-incomplete-warning');
  static const whenKeyDropdownKey = Key('node-property-when-key');
  static const whenOperatorDropdownKey = Key('node-property-when-operator');
  static const whenValueFieldKey = Key('node-property-when-value');
  static const whenDisabledHintKey = Key('node-property-when-disabled-hint');
  // REQ-PIPELINE-086: key for the `when_false: prune | continue` selector.
  static const whenFalseDropdownKey = Key('node-property-when-false');
  // REQ-UI-033 AC-002: "Interactive" toggle on script/agent nodes.
  static const interactiveSwitchKey = Key('node-property-interactive');
  // REQ-UI-098 AC-002: the Interactive row's Yes/No value text.
  static const interactiveValueKey = Key('node-property-interactive-value');
  // Topology construct editors (fan-out / pipeline).
  static const dynamicSwitchKey = Key('node-property-dynamic');
  static const dynamicConflictKey = Key('node-property-dynamic-conflict');
  static const policyDropdownKey = Key('node-property-policy');
  static const itemsSectionKey = Key('node-property-items');
  static const addItemKey = Key('node-property-add-item');
  static const pipelineRefFieldKey = Key('node-property-pipeline-ref');
  static Key itemFieldKey(int index) => Key('node-property-item-$index');
  static Key removeItemKey(int index) => Key('node-property-remove-item-$index');
  // REQ-UI-030: info affordance next to the run_lane label, and the exact
  // help text it reveals. The field names an engine concurrency lane, not a
  // git branch — the copy makes that explicit.
  static const runLaneHelpKey = Key('node-property-run-lane-help');
  static const runLaneHelpText =
      'Identifies a concurrency lane for runs starting at this entry point '
      '— not a git branch.';
  // REQ-UI-037 AC-001/AC-002: agent-node mode switch and inline-prompt field.
  static const agentModeSwitchKey = Key('node-property-agent-mode');
  static const promptFieldKey = Key('node-property-prompt');
  // REQ-UI-139: file-sourced prompt field of the three-way source control.
  static const promptFileFieldKey = Key('node-property-prompt-file');
  // REQ-UI-139 AC-002: notice and replace action of a node that still declares
  // the removed script_with_context type.
  static const removedTypeNoticeKey = Key('node-property-removed-type');
  static const replaceRemovedTypeKey =
      Key('node-property-replace-removed-type');
  // REQ-UI-068: contract dropdown options list and the unknown-contract
  // warning affordance.
  static const contractOptionsKey = Key('node-property-contract-options');
  static const contractUnknownWarningKey =
      Key('node-property-contract-unknown-warning');
  // REQ-UI-092 AC-001: marks the contract-related field within the
  // [_fieldsForType] output so [build] can split it into the Contract tab
  // rather than the Properties tab.
  static const contractFieldMarkerKey = Key('node-property-contract-marker');
  static const openSkillKey = Key('node-property-open-skill');
  // REQ-UI-118: opens the node's script in the read-only viewer. Wrapped in a
  // keyed row so [build] leaves it live in a read-only panel: viewing changes
  // nothing.
  static const openScriptActionKey = Key('node-property-open-script-action');
  static const openScriptKey = Key('node-property-open-script');
  static const noContractFieldKey = Key('node-property-no-contract');
  // REQ-PIPELINE-078 AC-006: context-mode chain -- fresh/shared, then (only
  // when shared) chained/specific, then (only when specific) the upstream
  // agent-node dropdown.
  static const contextModeDropdownKey = Key('node-property-context-mode');
  static const baseSessionKindDropdownKey =
      Key('node-property-base-session-kind');
  static const baseSessionNodeDropdownKey =
      Key('node-property-base-session-node');
  // REQ-UI-027: multi-line "Additional Context" textarea, its expand button and
  // drag-to-resize handle, and the expand-to-fullscreen modal's controls.
  static const additionalContextFieldKey =
      Key('node-property-additional-context');
  static const additionalContextExpandKey =
      Key('node-property-additional-context-expand');
  static const additionalContextResizeKey =
      Key('node-property-additional-context-resize');
  static const additionalContextModalKey =
      Key('node-property-additional-context-modal');
  static const additionalContextModalFieldKey =
      Key('node-property-additional-context-modal-field');
  static const additionalContextModalAcceptKey =
      Key('node-property-additional-context-modal-accept');
  static const additionalContextModalCancelKey =
      Key('node-property-additional-context-modal-cancel');

  @override
  State<NodePropertyPanel> createState() => _NodePropertyPanelState();
}

class _NodePropertyPanelState extends State<NodePropertyPanel> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _labelCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _contractCtrl;
  // REQ-UI-068: RawAutocomplete requires focusNode and textEditingController
  // to be supplied together (both or neither), so the field's own [FocusNode]
  // is created and owned here alongside [_contractCtrl] rather than left for
  // RawAutocomplete to manage internally.
  late final FocusNode _contractFocusNode;
  late final TextEditingController _promptCtrl;
  late final TextEditingController _promptFileCtrl;
  late final TextEditingController _scriptCtrl;
  late final TextEditingController _additionalContextCtrl;
  late final TextEditingController _inputCtrl;
  late final TextEditingController _runLaneCtrl;
  late final TextEditingController _maxConcurrentCtrl;

  // REQ-UI-067: one [FocusNode] per audited reference-accepting field, so
  // each can be wrapped in the shared [ReferenceAutocompleteField] --
  // RawAutocomplete requires the focusNode and textEditingController to be
  // supplied together, following the [_contractFocusNode] precedent above.
  late final FocusNode _inputFocusNode;
  late final FocusNode _promptFocusNode;
  late final FocusNode _additionalContextFocusNode;

  // REQ-UI-026: model dropdown state.
  String? _selectedModel;
  List<String> _availableModels = const [];
  bool _modelsLoading = false;

  // REQ-UI-068: contract dropdown state. [_contractsLoaded] distinguishes "no
  // onLoadContracts wired" / "still loading" from "loaded and genuinely
  // empty" so the unknown-contract warning never fires before the list has
  // had a chance to arrive.
  List<ContractInfo> _availableContracts = const [];
  bool _contractsLoading = false;
  bool _contractsLoaded = false;

  // REQ-UI-042: Conditional execution section state. [_configKeys] maps each
  // gateable config key to its detected type; [_whenKey] is the selected key
  // (null = no gate); [_whenOperator] applies to string/number keys;
  // [_whenBoolValue] is the gate polarity a boolean key's operator selects
  // ("is true" / "is false" — boolean keys have no separate value input); the
  // literal for string/number keys lives in [_whenValueCtrl].
  // [_whenFallbackType] preserves
  // the type inferred from an existing gate when its key is absent from the
  // currently-loaded config (e.g. config edited after the gate was authored).
  Map<String, ConfigKeyType> _configKeys = const {};
  bool _configKeysLoading = false;
  String? _whenKey;
  WhenOperator _whenOperator = WhenOperator.equals;
  bool _whenBoolValue = true;
  ConfigKeyType _whenFallbackType = ConfigKeyType.string;
  late final TextEditingController _whenValueCtrl;
  // REQ-PIPELINE-086: the `when_false` sibling selection. `null` means the
  // node omits the field (today's default prune behaviour); only meaningful
  // while [_whenKey] is non-null -- the selector itself is disabled/hidden
  // otherwise, mirroring the engine's "when_false requires when" refusal.
  String? _whenFalseValue;

  // REQ-UI-033 AC-002: "Interactive" toggle state, default off.
  bool _interactiveValue = false;

  // REQ-PIPELINE-078 AC-006: context-mode chain -- context (fresh/shared),
  // then (only when shared) the base-session kind (chained/specific), then
  // (only when specific) the chosen upstream agent node's mapKey. Seeded
  // from the node in [initState]/[didUpdateWidget], matching every other
  // dropdown's seed-on-node-change pattern.
  // `fresh`, `shared` or `fork` (REQ-PIPELINE-083): a node's session mode is
  // three-valued, so a boolean here would silently rewrite `fork` to `fresh`
  // on the next save.
  String _contextMode = 'fresh';
  bool _specificBase = false;
  String? _selectedBaseNodeId;

  // REQ-PIPELINE-079 AC-007: a `pipeline` node shares the base-session kind
  // and node dropdowns with a shared-context agent, but has no context mode
  // of its own -- this distinguishes the two in the emit path above.
  bool get _isPipelineNode => widget.node.type == DagNodeKind.pipeline;

  // Pipeline-node sub-pipeline reference (AC-002).
  late final TextEditingController _pipelineRefCtrl;

  // REQ-EXTENSION-026: bounded-retry field group state. The block carries a
  // closed key set (see [EditorNode.retry]), so this raw field-group (rather
  // than the dropdown-composed UX the Conditional execution section uses)
  // reads and writes exactly its three keys.
  late final TextEditingController _retryMaxAttemptsCtrl;
  late final TextEditingController _retryFromCtrl;
  late final TextEditingController _retryWhenCtrl;
  // Set while the retry group is partially filled in. All three keys are
  // required by the engine, so an incomplete group emits no block at all and
  // this drives the inline warning that says so.
  bool _retryIncomplete = false;

  // Fan-out construct state (AC-001).
  bool _dynamicValue = false;
  String? _policyValue;
  final List<TextEditingController> _itemCtrls = [];
  final List<Key> _itemKeys = [];
  int _nextItemKey = 0;
  // OQ-002: set when the user tries to enable Dynamic while Items is
  // non-empty. The toggle is refused (items are never auto-cleared) and this
  // inline warning is shown until the conflict is resolved.
  bool _dynamicConflict = false;

  // REQ-UI-139 AC-001: agent instruction source. Contract is the
  // default for new nodes; a node carrying `prompt_file:` opens in Prompt
  // file, one carrying `prompt:` in Prompt text. The three controllers stay
  // alive across mode switches so a value is restored when its mode returns;
  // only the active mode's key is emitted.
  AgentPromptSource _promptSource = AgentPromptSource.contract;

  static AgentPromptSource _seedPromptSource(EditorNode node) {
    if (node.promptFile != null) return AgentPromptSource.promptFile;
    if (node.prompt != null) return AgentPromptSource.promptText;
    if (node.contract != null) return AgentPromptSource.contract;
    return node.selectedPromptSource ?? AgentPromptSource.contract;
  }

  TextEditingController _promptSourceController(AgentPromptSource source) =>
      switch (source) {
        AgentPromptSource.contract => _contractCtrl,
        AgentPromptSource.promptText => _promptCtrl,
        AgentPromptSource.promptFile => _promptFileCtrl,
      };

  // The text a source's field opens with: the node's own value, or the value
  // kept when that source was switched away from.
  static String _seedPromptSourceText(
          EditorNode node, AgentPromptSource source) =>
      switch (source) {
        AgentPromptSource.contract => node.contract,
        AgentPromptSource.promptText => node.prompt,
        AgentPromptSource.promptFile => node.promptFile,
      } ??
      node.promptSourceDrafts[source] ??
      '';

  // An agent node saves the active source's value only.
  String? _savedPromptSourceValue(AgentPromptSource source) =>
      source == _promptSource
          ? _nullIfEmpty(_promptSourceController(source).text)
          : null;

  // REQ-UI-027 AC-001: user-adjustable height of the "Additional Context"
  // textarea. Seeded to ~8 lines; the drag handle mutates it, clamped between a
  // sane minimum and maximum. Only one Additional Context field is ever visible
  // at a time (agent XOR agent router node), so a single height value suffices.
  static const double _additionalContextDefaultHeight = 184;
  static const double _additionalContextMinHeight = 96;
  static const double _additionalContextMaxHeight = 600;
  double _additionalContextHeight = _additionalContextDefaultHeight;

  @override
  void initState() {
    super.initState();
    // REQ-UI-028 bug-001: seed from the raw custom name only (empty when the
    // node has no custom name). Seeding from displayName would pre-fill the
    // mapKey, and _emitUpdate would then persist that mapKey as a spurious
    // custom `name` the moment any other field is edited.
    _nameCtrl = TextEditingController(text: widget.node.name ?? '');
    _labelCtrl = TextEditingController(text: widget.node.label ?? '');
    _groupCtrl = TextEditingController(text: _groupText(widget.node));
    _contractCtrl = TextEditingController(
        text: _seedPromptSourceText(widget.node, AgentPromptSource.contract));
    _contractFocusNode = FocusNode();
    _promptCtrl = TextEditingController(
        text: _seedPromptSourceText(widget.node, AgentPromptSource.promptText));
    _promptFileCtrl = TextEditingController(
        text: _seedPromptSourceText(widget.node, AgentPromptSource.promptFile));
    _promptSource = _seedPromptSource(widget.node);
    _scriptCtrl = TextEditingController(text: widget.node.script ?? '');
    _additionalContextCtrl =
        TextEditingController(text: widget.node.additionalContext ?? '');
    _inputCtrl = TextEditingController(text: _displayInputRef(widget.node.input));
    _inputFocusNode = FocusNode();
    _promptFocusNode = FocusNode();
    _additionalContextFocusNode = FocusNode();
    _runLaneCtrl = TextEditingController(text: widget.node.runLane ?? '');
    _maxConcurrentCtrl = TextEditingController(
      text: widget.node.maxConcurrentRuns?.toString() ?? '',
    );
    _selectedModel = widget.node.model;
    _interactiveValue = widget.node.interactive == true;
    _contextMode = _seededContextMode(widget.node.context);
    _specificBase = widget.node.baseSession != null &&
        widget.node.baseSession != 'predecessor';
    _selectedBaseNodeId = _specificBase ? widget.node.baseSession : null;
    _pipelineRefCtrl =
        TextEditingController(text: widget.node.pipelineRef ?? '');
    final retry = widget.node.retry;
    _retryMaxAttemptsCtrl =
        TextEditingController(text: retry?['max_attempts']?.toString() ?? '');
    _retryFromCtrl = TextEditingController(text: retry?['from']?.toString() ?? '');
    _retryWhenCtrl = TextEditingController(text: retry?['when']?.toString() ?? '');
    _seedFanOutState();
    // REQ-UI-042: the Conditional execution section renders for every node
    // type, so config keys load and the gate is seeded regardless of type.
    _whenValueCtrl = TextEditingController();
    _seedWhenFromNode();
    _loadConfigKeys();
    if (widget.node.type == DagNodeKind.agent) {
      _loadModels();
      _loadContracts();
    }
  }

  @override
  void didUpdateWidget(covariant NodePropertyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node.id != widget.node.id) {
      // REQ-UI-028 bug-001: raw custom name only — see initState.
      _nameCtrl.text = widget.node.name ?? '';
      _labelCtrl.text = widget.node.label ?? '';
      _groupCtrl.text = _groupText(widget.node);
      _contractCtrl.text =
          _seedPromptSourceText(widget.node, AgentPromptSource.contract);
      // REQ-UI-037: reseed the prompt field and instruction-source mode from
      // the newly selected node rather than carrying over the previous one's.
      _promptCtrl.text =
          _seedPromptSourceText(widget.node, AgentPromptSource.promptText);
      _promptFileCtrl.text =
          _seedPromptSourceText(widget.node, AgentPromptSource.promptFile);
      _promptSource = _seedPromptSource(widget.node);
      _scriptCtrl.text = widget.node.script ?? '';
      _additionalContextCtrl.text = widget.node.additionalContext ?? '';
      // REQ-UI-027 AC-001: reset the resizable textarea to its default height
      // when a different node is selected rather than carrying the previous
      // node's manual resize over.
      _additionalContextHeight = _additionalContextDefaultHeight;
      _inputCtrl.text = _displayInputRef(widget.node.input);
      _runLaneCtrl.text = widget.node.runLane ?? '';
      _maxConcurrentCtrl.text =
          widget.node.maxConcurrentRuns?.toString() ?? '';
      // REQ-UI-026 AC-004: reload models whenever the active node changes.
      _selectedModel = widget.node.model;
      _availableModels = const [];
      // REQ-UI-068: reload contracts whenever the active node changes, and
      // reset [_contractsLoaded] so the unknown-contract warning does not
      // flash against the previous node's list during the reload gap.
      _availableContracts = const [];
      _contractsLoaded = false;
      // REQ-UI-033 AC-002: reseed the Interactive toggle from the newly
      // selected node rather than carrying over the previous node's value.
      _interactiveValue = widget.node.interactive == true;
      // REQ-PIPELINE-078 AC-006: reseed the context-mode chain from the
      // newly selected node rather than carrying over the previous one's.
      _contextMode = _seededContextMode(widget.node.context);
      _specificBase = widget.node.baseSession != null &&
          widget.node.baseSession != 'predecessor';
      _selectedBaseNodeId = _specificBase ? widget.node.baseSession : null;
      // Reseed the topology construct editors from the newly selected node.
      _pipelineRefCtrl.text = widget.node.pipelineRef ?? '';
      final retry = widget.node.retry;
      _retryMaxAttemptsCtrl.text = retry?['max_attempts']?.toString() ?? '';
      _retryFromCtrl.text = retry?['from']?.toString() ?? '';
      _retryWhenCtrl.text = retry?['when']?.toString() ?? '';
      _retryIncomplete = false;
      _seedFanOutState();
      // REQ-UI-042: re-seed the conditional-execution gate from the newly
      // selected node. Config keys are workspace-scoped and already loaded, so
      // they are not re-fetched here.
      _seedWhenFromNode();
      if (widget.node.type == DagNodeKind.agent) {
        _loadModels();
        _loadContracts();
      }
    }
  }

  // Rebuilds the fan-out editor state (dynamic flag, policy, item controllers)
  // from the currently selected node. Called on init and whenever the active
  // node changes so the editor never shows a stale construct config.
  void _seedFanOutState() {
    _dynamicValue = widget.node.isDynamic;
    _policyValue = widget.node.fanOutPolicy;
    _dynamicConflict = false;
    _disposeItemCtrls();
    for (final item in widget.node.items ?? const <String>[]) {
      _addItemController(item);
    }
  }

  void _addItemController(String text) {
    _itemCtrls.add(TextEditingController(text: text));
    _itemKeys.add(ValueKey('item-${_nextItemKey++}'));
  }

  void _disposeItemCtrls() {
    for (final controller in _itemCtrls) {
      controller.dispose();
    }
    _itemCtrls.clear();
    _itemKeys.clear();
  }

  // The current non-empty item values, in editor order. Empty rows (a freshly
  // added item the user has not typed into yet) are excluded so they never
  // reach the saved YAML.
  List<String> _currentItems() =>
      _itemCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();

  Future<void> _loadModels() async {
    final loader = widget.onLoadModels;
    if (loader == null) return;
    if (!mounted) return;
    setState(() => _modelsLoading = true);
    try {
      final models = await loader();
      if (!mounted) return;
      final keys = models.keys.toList()..sort();
      setState(() {
        _availableModels = keys;
        // Keep current selection only if it is still in the new list.
        if (_selectedModel != null && !keys.contains(_selectedModel)) {
          _selectedModel = null;
        }
        _modelsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _availableModels = const [];
        _modelsLoading = false;
      });
    }
  }

  // REQ-UI-068 AC-001: load the workspace's available contracts for the
  // Contract field's filterable dropdown. `onLoadContracts` absent (e.g. a
  // test that does not wire it) leaves [_contractsLoaded] false forever, so
  // the unknown-contract warning never activates for callers that opt out of
  // the dropdown entirely -- the field then behaves as the plain free-text
  // field it always was.
  Future<void> _loadContracts() async {
    final loader = widget.onLoadContracts;
    if (loader == null) return;
    if (!mounted) return;
    setState(() => _contractsLoading = true);
    try {
      final contracts = await loader();
      if (!mounted) return;
      final sorted = contracts.toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      setState(() {
        _availableContracts = sorted;
        _contractsLoading = false;
        _contractsLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _availableContracts = const [];
        _contractsLoading = false;
        _contractsLoaded = true;
      });
    }
  }

  // REQ-UI-042: load the gateable config keys (with detected types) for the
  // Conditional execution section. An empty map (missing config or no scalar
  // keys) drives the disabled empty-state hint.
  Future<void> _loadConfigKeys() async {
    final loader = widget.onLoadConfigKeys;
    if (loader == null) return;
    if (!mounted) return;
    setState(() => _configKeysLoading = true);
    try {
      final raw = await loader();
      if (!mounted) return;
      setState(() {
        _configKeys = _parseConfigKeyTypes(raw);
        _configKeysLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _configKeys = const {};
        _configKeysLoading = false;
      });
    }
  }

  static Map<String, ConfigKeyType> _parseConfigKeyTypes(
      Map<String, String> raw) {
    final result = <String, ConfigKeyType>{};
    for (final entry in raw.entries) {
      switch (entry.value) {
        case 'boolean':
          result[entry.key] = ConfigKeyType.boolean;
        case 'number':
          result[entry.key] = ConfigKeyType.number;
        case 'string':
          result[entry.key] = ConfigKeyType.string;
      }
    }
    return result;
  }

  // REQ-UI-042: re-hydrate the section controls from the node's current `when`
  // gate. A null/unparseable gate leaves the section empty (no key selected).
  void _seedWhenFromNode() {
    _whenKey = null;
    _whenOperator = WhenOperator.equals;
    _whenBoolValue = true;
    _whenFallbackType = ConfigKeyType.string;
    _whenValueCtrl.text = '';
    // REQ-PIPELINE-086: seeded independently of whether `when` parses below --
    // it round-trips verbatim off the node model, not off the composed gate.
    _whenFalseValue = widget.node.whenFalse;
    final raw = widget.node.when;
    if (raw == null) return;
    final parsed = parseWhenExpression(raw);
    if (parsed == null) return;
    // This section composes `config.<key>` gates only. A `nodes.<id>.<key>`
    // gate shares the parse shape but not the namespace, and seeding it here
    // would drop the node reference and rewrite the gate as `config.<key>` on
    // the next interaction, so it is left unseeded instead.
    if (parsed.namespace != WhenNamespace.config) return;
    _whenKey = parsed.key;
    if (parsed.operator == null) {
      // Bare `config.<key>` truthy check — a boolean key set to true.
      _whenFallbackType = ConfigKeyType.boolean;
      _whenBoolValue = true;
      return;
    }
    _whenOperator = parsed.operator!;
    final literal = parsed.unquotedLiteral ?? '';
    if (literal == 'true' || literal == 'false') {
      _whenFallbackType = ConfigKeyType.boolean;
      _whenBoolValue = literal == 'true';
    } else {
      final token = parsed.literalToken ?? '';
      final wasQuoted = token.length >= 2 &&
          (token.startsWith('"') || token.startsWith("'"));
      _whenFallbackType =
          wasQuoted ? ConfigKeyType.string : ConfigKeyType.number;
      _whenValueCtrl.text = literal;
    }
  }

  // The effective type of the selected key: the loaded config type when known,
  // otherwise the type inferred from an existing gate expression.
  ConfigKeyType _effectiveWhenType() =>
      _configKeys[_whenKey] ?? _whenFallbackType;

  // REQ-UI-042: compose the current section state into a `when` expression and
  // bubble it up via the node-update callback. A cleared key removes `when`
  // entirely; an incomplete numeric literal writes no gate rather than an
  // invalid expression.
  void _emitWhenUpdate() {
    final key = _whenKey;
    if (key == null) {
      _writeWhen(null);
      return;
    }
    switch (_effectiveWhenType()) {
      case ConfigKeyType.boolean:
        _writeWhen(composeBooleanWhen(key, value: _whenBoolValue));
      case ConfigKeyType.number:
        final text = _whenValueCtrl.text.trim();
        if (text.isEmpty || num.tryParse(text) == null) {
          _writeWhen(null);
        } else {
          _writeWhen(composeNumberWhen(key, _whenOperator, text));
        }
      case ConfigKeyType.string:
        _writeWhen(composeStringWhen(key, _whenOperator, _whenValueCtrl.text));
    }
  }

  void _writeWhen(String? composed) {
    // REQ-PIPELINE-086: a cleared gate carries no `when_false` either -- the
    // engine refuses that combination at startup, and the selector itself
    // is hidden once `when` is gone, so the stale value cannot be re-shown.
    final clearWhenFalse = composed == null && _whenFalseValue != null;
    if (clearWhenFalse) {
      setState(() => _whenFalseValue = null);
    }
    final updated = widget.node.copyWith(
      when: () => composed,
      whenFalse: clearWhenFalse ? () => null : null,
    );
    widget.onUpdate(updated, coalesceKey: 'node-${widget.node.id}-when');
  }

  // REQ-PIPELINE-086: emit the `when_false` selector's current value. Only
  // called while a `when` gate is set (the selector is disabled otherwise),
  // so no companion clear-of-`when` logic is needed here.
  void _writeWhenFalse(String? value) {
    setState(() => _whenFalseValue = value);
    final updated = widget.node.copyWith(whenFalse: () => value);
    widget.onUpdate(updated, coalesceKey: 'node-${widget.node.id}-when-false');
  }

  // REQ-EXTENSION-026: emit the retry block from the three raw fields. The
  // engine's `_validate_retry_config` hard-requires all three keys and
  // rejects any extra, so a partially filled group emits no block at all
  // rather than one the server would reject at startup with a FATAL.
  void _emitRetry() {
    final maxAttempts = int.tryParse(_retryMaxAttemptsCtrl.text.trim());
    final from = _nullIfEmpty(_retryFromCtrl.text);
    final when = _nullIfEmpty(_retryWhenCtrl.text);
    final complete = maxAttempts != null && from != null && when != null;
    final updated = widget.node.copyWith(
      retry: () => complete
          ? <String, dynamic>{
              'max_attempts': maxAttempts,
              'from': from,
              'when': when,
            }
          : null,
    );
    setState(() => _retryIncomplete = !complete && _retryGroupIsDirty());
    widget.onUpdate(updated, coalesceKey: 'node-${widget.node.id}-retry');
  }

  // A retry group the author has started filling in but has not completed.
  // An entirely empty group is the normal "no retry" state, not an error.
  bool _retryGroupIsDirty() =>
      _retryMaxAttemptsCtrl.text.trim().isNotEmpty ||
      _retryFromCtrl.text.trim().isNotEmpty ||
      _retryWhenCtrl.text.trim().isNotEmpty;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _labelCtrl.dispose();
    _groupCtrl.dispose();
    _contractCtrl.dispose();
    _contractFocusNode.dispose();
    _promptCtrl.dispose();
    _promptFileCtrl.dispose();
    _scriptCtrl.dispose();
    _additionalContextCtrl.dispose();
    _inputCtrl.dispose();
    _inputFocusNode.dispose();
    _promptFocusNode.dispose();
    _additionalContextFocusNode.dispose();
    _runLaneCtrl.dispose();
    _maxConcurrentCtrl.dispose();
    _pipelineRefCtrl.dispose();
    _retryMaxAttemptsCtrl.dispose();
    _retryFromCtrl.dispose();
    _retryWhenCtrl.dispose();
    _disposeItemCtrls();
    _whenValueCtrl.dispose();
    super.dispose();
  }

  // REQ-UI-048 AC-005: [fieldKey] identifies which field's [TextField]
  // triggered the emit. Rapid bursts on the same field collapse into one
  // undo step via the controller's 300ms coalescing window; switching
  // fields starts a new entry.
  void _emitUpdate(String fieldKey) {
    final nameText = _nameCtrl.text.trim();
    // Empty name clears the custom label; the node then falls back to
    // displaying its human-assigned mapKey (never the raw uuid).
    final resolvedName = nameText.isEmpty ? null : nameText;
    // REQ-UI-077 bug-001: this is the emit path for every scalar field on the
    // panel, so it re-emits the Name field's current text even when the edit
    // was to an unrelated field. Re-emitting an unchanged name must not promote
    // a loader-synthesised name to an authored one — only a genuine rename
    // clears the provenance flag.
    final nameUnchanged = resolvedName == widget.node.name;
    final isRemovedType = widget.node.removedType != null;
    final updated = widget.node.copyWith(
      name: () => resolvedName,
      nameIsSynthesized:
          nameUnchanged ? widget.node.nameIsSynthesized : false,
      label: () => _nullIfEmpty(_labelCtrl.text),
      // Only an edit of the Group field itself replaces the declared value,
      // which need not be a string.
      group: () => _groupCtrl.text == _groupText(widget.node)
          ? widget.node.group
          : _nullIfEmpty(_groupCtrl.text),
      // REQ-UI-139 AC-001: only the active source's key is saved; the other
      // sources' values are kept beside the node for a switch back. A node of
      // the removed type has no source control, so it keeps what it declared.
      contract: () => isRemovedType
          ? widget.node.contract
          : _savedPromptSourceValue(AgentPromptSource.contract),
      prompt: () => isRemovedType
          ? widget.node.prompt
          : _savedPromptSourceValue(AgentPromptSource.promptText),
      promptFile: () => isRemovedType
          ? widget.node.promptFile
          : _savedPromptSourceValue(AgentPromptSource.promptFile),
      selectedPromptSource: _promptSource,
      promptSourceDrafts: {
        for (final source in AgentPromptSource.values)
          if (source != _promptSource &&
              _promptSourceController(source).text.trim().isNotEmpty)
            source: _promptSourceController(source).text.trim(),
      },
      script: () =>
          isRemovedType ? widget.node.script : _nullIfEmpty(_scriptCtrl.text),
      model: () => _selectedModel,
      additionalContext: () => _nullIfEmpty(_additionalContextCtrl.text),
      input: () => _nullIfEmpty(_storedInputRef(_inputCtrl.text)),
      runLane: () => _nullIfEmpty(_runLaneCtrl.text),
      maxConcurrentRuns: () {
        final text = _maxConcurrentCtrl.text.trim();
        return text.isEmpty ? null : int.tryParse(text);
      },
      // REQ-UI-033 AC-002: `true` when the toggle is on; `null` (removes the
      // YAML field, implicit default `false`) when off.
      interactive: () => _interactiveValue ? true : null,
      // REQ-PIPELINE-078 AC-006: `context: shared` only when the mode
      // switch selects it; `null` (implicit `fresh` default) otherwise. A
      // `pipeline` node has no context mode (REQ-PIPELINE-079 AC-007) and
      // never emits this field.
      context: () =>
          (_isPipelineNode || _contextMode == 'fresh') ? null : _contextMode,
      // `base_session` is emitted only for the `specific` kind -- `chained`
      // serialises as omitted (the `predecessor` default), matching the
      // field's own omission rule. For an agent node it is additionally
      // gated on `shared`; a `pipeline` node has no such gate since it has
      // no context mode to begin with.
      baseSession: () =>
          ((_isPipelineNode || _continuesSession) && _specificBase)
              ? _selectedBaseNodeId
              : null,
    );
    widget.onUpdate(updated, coalesceKey: 'node-${widget.node.id}-$fieldKey');
  }

  static String _groupText(EditorNode node) => node.group?.toString() ?? '';

  static String? _nullIfEmpty(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  // REQ-UI-067 Task 02: matches a hand-pasted/hand-typed wrapped node
  // reference (`${nodes.<id>.<channel>}`), captured for the defensive unwrap
  // in [_storedInputRef]. Private mirror of the pattern
  // `EditorNode._nodeRefPattern` uses for the same shape -- that field is
  // private to `editor_pipeline.dart` and not reusable here.
  static final RegExp _wrappedNodeRefPattern =
      RegExp(r'^\$\{nodes\.([^.}]+)\.([^}]+)\}$');

  // Converts the stored `<uuid>.<channel>` form into the fully-qualified
  // `<node-id>.<channel>` form for the Input field. The channel suffix
  // (or its absence) is preserved verbatim; only the leading `<uuid>` is
  // rewritten when a matching node-id exists. An unknown uuid passes through
  // unchanged so the field still shows _something_ rather than going blank.
  //
  // REQ-UI-067 Task 02: a full `${...}` expression token (e.g. a
  // round-tripped `${pipeline.<name>}` reference) passes through unchanged,
  // with no uuid/mapKey translation -- there is no node-id segment to
  // rewrite. This was already today's fall-through behaviour (the dot-split
  // below finds no match in [widget.nodeNamesById] for a `${pipeline`
  // prefix and returns [stored] verbatim); the explicit guard makes the
  // intent legible and protects it from a future lookup change.
  String _displayInputRef(String? stored) {
    if (stored == null || stored.isEmpty) return '';
    if (stored.startsWith(r'${') && stored.endsWith('}')) return stored;
    final dot = stored.indexOf('.');
    final sourceId = dot < 0 ? stored : stored.substring(0, dot);
    final suffix = dot < 0 ? '' : stored.substring(dot);
    final nodeId = widget.nodeNamesById[sourceId];
    return nodeId == null ? stored : '$nodeId$suffix';
  }

  // Inverse of [_displayInputRef]. Resolves a typed `<node-id>.<channel>`
  // back to `<uuid>.<channel>` for storage. Unknown node-ids pass through so
  // a hand-typed raw uuid (or a free-form upstream ref a power user wants to
  // edit literally) still saves verbatim.
  String _storedInputRef(String displayed) {
    final trimmed = displayed.trim();
    if (trimmed.isEmpty) return '';
    // REQ-UI-067 Task 02 defensive unwrap: a hand-pasted or hand-typed
    // `${nodes.<id>.<channel>}` token is reduced to the bare `<id>.<channel>`
    // form before the mapKey reverse lookup below, so it cannot double-wrap
    // into `${nodes.${nodes.<id>.<channel>}}` on save. Task 04's
    // autocomplete inserts the bare form by construction; this path exists
    // purely for hand-entered values.
    final wrappedNodeRef = _wrappedNodeRefPattern.firstMatch(trimmed);
    final unwrapped = wrappedNodeRef == null
        ? trimmed
        : '${wrappedNodeRef.group(1)}.${wrappedNodeRef.group(2)}';
    // A full `${...}` expression token that is not the `${nodes....}` wrap
    // above (e.g. a round-tripped `${pipeline.<name>}` reference) passes
    // through unchanged -- there is no node-id segment to translate.
    if (wrappedNodeRef == null &&
        unwrapped.startsWith(r'${') &&
        unwrapped.endsWith('}')) {
      return unwrapped;
    }
    final dot = unwrapped.indexOf('.');
    final sourcePart = dot < 0 ? unwrapped : unwrapped.substring(0, dot);
    final suffix = dot < 0 ? '' : unwrapped.substring(dot);
    // Reverse-lookup the uuid whose node-id (mapKey) matches the typed prefix.
    // Node-ids are the YAML dict keys and are unique per pipeline, so at most
    // one entry matches.
    for (final entry in widget.nodeNamesById.entries) {
      if (entry.value == sourcePart) {
        return '${entry.key}$suffix';
      }
    }
    return unwrapped;
  }

  // REQ-UI-023 AC-001: bubble outputs-section changes up via the
  // node-update callback. Keeps every other field unchanged so a single
  // outputs-row edit doesn't accidentally re-emit stale form values.
  void _emitOutputsUpdate(ScriptOutputs? outputs) {
    final updated = widget.node.copyWith(outputs: () => outputs);
    // REQ-UI-048 AC-005: rapid outputs edits coalesce into one undo step.
    widget.onUpdate(
      updated,
      coalesceKey: 'node-${widget.node.id}-outputs',
    );
  }

  // AC-002: bubble the pipeline-node sub-pipeline reference up on edit.
  void _emitPipelineRef() {
    final updated = widget.node.copyWith(
      pipelineRef: () => _nullIfEmpty(_pipelineRefCtrl.text),
    );
    widget.onUpdate(
      updated,
      coalesceKey: 'node-${widget.node.id}-pipeline-ref',
    );
  }

  // AC-001: bubble the fan-out construct config (dynamic flag, policy, item
  // list) up on any edit. Dynamic and items are mutually exclusive per
  // REQ-PIPELINE-017 AC-001, so items are dropped whenever Dynamic is on.
  void _emitFanOut(String fieldKey) {
    final items = _currentItems();
    final updated = widget.node.copyWith(
      isDynamic: _dynamicValue,
      items: () => (_dynamicValue || items.isEmpty) ? null : items,
      fanOutPolicy: () => _policyValue,
    );
    widget.onUpdate(updated, coalesceKey: 'node-${widget.node.id}-$fieldKey');
  }

  // OQ-002: enabling Dynamic while the item list is non-empty is refused with
  // an inline warning rather than silently clearing the author's items. The
  // engine rejects the dynamic+items conflict at parse time, so the editor
  // mirrors that Fail-Fast contract by blocking the switch.
  void _onDynamicToggled(bool value) {
    if (value && _currentItems().isNotEmpty) {
      setState(() => _dynamicConflict = true);
      return;
    }
    setState(() {
      _dynamicValue = value;
      _dynamicConflict = false;
    });
    _emitFanOut('dynamic');
  }

  void _onAddItem() {
    setState(() => _addItemController(''));
  }

  void _onRemoveItem(int index) {
    setState(() {
      _itemCtrls[index].dispose();
      _itemCtrls.removeAt(index);
      _itemKeys.removeAt(index);
    });
    _emitFanOut('items');
  }

  void _onReorderItems(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final controller = _itemCtrls.removeAt(oldIndex);
      final key = _itemKeys.removeAt(oldIndex);
      _itemCtrls.insert(newIndex, controller);
      _itemKeys.insert(newIndex, key);
    });
    _emitFanOut('items');
  }

  // REQ-UI-092 AC-001: splits the full per-node-kind field list into the
  // Contract-tab slice (fields wrapped with [contractFieldMarkerKey]) and
  // the Properties-tab slice (everything else), rather than duplicating
  // [_fieldsForType]'s per-kind construction for each tab.
  // REQ-UI-102 AC-1: a read-only panel absorbs pointer events field by field,
  // so the one action that only reads (Open script) can stay live.
  Widget _guardReadOnly(Widget field) {
    if (field.key == NodePropertyPanel.openScriptActionKey) return field;
    return AbsorbPointer(absorbing: widget.readOnly, child: field);
  }

  List<Widget> _sectionFields() {
    final allFields = _fieldsForType(widget.node.type);
    if (widget.section == NodePropertySection.all) return allFields;
    bool isContractField(Widget w) =>
        w.key == NodePropertyPanel.contractFieldMarkerKey;
    if (widget.section == NodePropertySection.contract) {
      final contractFields = allFields.where(isContractField).toList();
      if (contractFields.isNotEmpty) return contractFields;
      return [
        Padding(
          key: NodePropertyPanel.noContractFieldKey,
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'This node type has no contract.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ];
    }
    return allFields.where((w) => !isContractField(w)).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: NodePropertyPanel.panelKey,
      width: widget.width,
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: widget.showHeader
          ? BoxDecoration(
              color: context.tokens.colors.surface,
              border: Border(
                left: BorderSide(color: Theme.of(context).dividerColor),
              ),
            )
          : null,
      // Provide a Material ancestor beneath the decorated Container so the
      // panel's ListTile-based fields (e.g. the Interactive SwitchListTile)
      // paint their ink/background on it rather than being masked by the
      // Container's BoxDecoration colour (Flutter's ListTile debug assertion).
      // Transparent so the surface colour above still shows through.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showHeader) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.node.displayName,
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
              const SizedBox(height: 4),
              Text(
                widget.node.prefabUnresolved
                    ? 'Prefab · ${widget.node.prefabRef}'
                    : nodeKindLabel(
                        widget.node.type,
                        interactive: widget.node.interactive == true,
                      ),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const Divider(height: 24),
            ],
            Expanded(
              child: ListView(
                children: [
                  if (widget.overlay != null &&
                      widget.section != NodePropertySection.contract)
                    _guardReadOnly(OverlayMarker(overlay: widget.overlay!)),
                  ..._sectionFields().map(_guardReadOnly),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _fieldsForType(DagNodeKind type) {
    final fields = <Widget>[];

    // Editable friendly name field.
    fields.add(_textField(
      'Name',
      _nameCtrl,
      'name',
      key: NodePropertyPanel.nameFieldKey,
      tooltip: AppTooltips.propertiesPanel.name,
    ));

    // Start nodes are pipeline entry points and have no upstream source,
    // so the Input field is meaningless and misleading for them (REQ-UI-029 AC-001).
    if (type != DagNodeKind.start) {
      fields.add(_inputField());
    }

    switch (type) {
      case DagNodeKind.start:
        fields.add(_runLaneField());
        fields.add(
            _textField('Max Concurrent Runs', _maxConcurrentCtrl, 'max-concurrent'));
      case DagNodeKind.watch:
        fields.add(_runLaneField());
        fields.add(
            _textField('Max Concurrent Runs', _maxConcurrentCtrl, 'max-concurrent'));
      case DagNodeKind.agent:
        // REQ-UI-139 AC-002: a node of the removed type says what replaced it
        // instead of offering a prompt source it cannot save.
        if (widget.node.removedType != null) {
          fields.add(_removedTypeNotice());
        } else {
          fields.addAll(_promptSourceFields());
        }
        fields.add(_modelDropdown());
        fields.add(_contextModeDropdown());
        if (_continuesSession) {
          fields.add(_baseSessionKindDropdown());
          if (_specificBase) {
            fields.add(_baseSessionNodeDropdown());
          }
        }
        fields.add(_additionalContextField());
        fields.add(_interactiveSwitch());
      case DagNodeKind.script:
        fields.add(_scriptFieldWithPicker());
        fields.addAll(_openScriptAction());
        fields.add(_interactiveSwitch());
        // REQ-UI-023 AC-001: Outputs section for script nodes.
        fields.add(const Divider(height: 24));
        // [nodeId] lets the section distinguish "different node selected"
        // (must re-hydrate) from "user typing on the same node" (must keep
        // existing controllers + cursor positions). See feedback Bug #4.
        fields.add(OutputsSection(
          nodeId: widget.node.id,
          outputs: widget.node.outputs,
          referencedOutputs: widget.referencedOutputs,
          onChanged: _emitOutputsUpdate,
        ));
      case DagNodeKind.agentRouter:
        fields.add(KeyedSubtree(
          key: NodePropertyPanel.contractFieldMarkerKey,
          child: _textField(
            'Contract',
            _contractCtrl,
            'contract',
            tooltip: AppTooltips.propertiesPanel.contract,
          ),
        ));
        fields.add(_additionalContextField());
      case DagNodeKind.hitl:
        fields.add(_textField('Label', _labelCtrl, 'label'));
      case DagNodeKind.fanOut:
        fields.addAll(_fanOutFields());
      case DagNodeKind.merge:
        // Merge nodes carry no construct-specific fields beyond the common
        // Name / Input already rendered above (AC-003). The merge construct
        // is a pure synchronisation barrier (REQ-PIPELINE-017) whose only
        // author-facing wiring is its upstream `input:` / `converge:` edges,
        // so the panel stays minimal by design — there is nothing else to
        // edit here.
        break;
      case DagNodeKind.pipeline:
        fields.add(_pipelineRefField());
        // REQ-PIPELINE-079 AC-007: a `pipeline` node hands its resolved base
        // session down across the nested-run boundary the same way a shared-
        // context agent resumes one -- reuse the same two dropdowns. There is
        // no context-mode dropdown here: a `pipeline` node has no context
        // mode, so "specific" is offered directly rather than gated behind
        // "shared".
        fields.add(_baseSessionKindDropdown());
        if (_specificBase) {
          fields.add(_baseSessionNodeDropdown());
        }
      case DagNodeKind.review:
        // A review node's only author-facing wiring is the common Input
        // field above (the '${nodes.<producer>.output}' reference to the
        // node under review) — there is no construct-specific field to add,
        // the same minimal shape as merge above.
        break;
    }

    fields.add(_textField(
      'Group',
      _groupCtrl,
      'group',
      tooltip: AppTooltips.propertiesPanel.group,
    ));

    // REQ-UI-042: the Conditional execution section renders for every node
    // type, so it is appended after the type-specific fields.
    fields.add(const Divider(height: 24));
    fields.add(_conditionalExecutionSection());
    // REQ-EXTENSION-026: the bounded-retry field group also renders for
    // every node type -- a retry declares the deciding node's own re-entry
    // point, so it is not scoped to any one construct.
    fields.add(const Divider(height: 24));
    fields.add(_retrySection());
    return fields;
  }

  // REQ-EXTENSION-026: authoring surface for a node's bounded `retry:`
  // block. Three raw fields (max_attempts, from, when) rather than the
  // dropdown-composed UX above -- `when` here is over the declaring node's
  // own typed outputs, not a `nodes.<id>.<key>` cross-node reference, so no
  // node picker applies.
  Widget _retrySection() {
    final labelColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      key: NodePropertyPanel.retrySectionKey,
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Retry',
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: labelColor),
          ),
          const SizedBox(height: 8),
          TextField(
            key: NodePropertyPanel.retryMaxAttemptsFieldKey,
            controller: _retryMaxAttemptsCtrl,
            decoration: const InputDecoration(
              label: Text('Max attempts', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              helperText: 'Bounded retry count (0 disables retry)',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            keyboardType: TextInputType.number,
            onChanged: (_) => _emitRetry(),
          ),
          const SizedBox(height: 8),
          TextField(
            key: NodePropertyPanel.retryFromFieldKey,
            controller: _retryFromCtrl,
            decoration: const InputDecoration(
              label: Text('From', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              helperText: 'Node id to re-enter on retry',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => _emitRetry(),
          ),
          const SizedBox(height: 8),
          TextField(
            key: NodePropertyPanel.retryWhenFieldKey,
            controller: _retryWhenCtrl,
            decoration: const InputDecoration(
              label: Text('When (required)', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              helperText:
                  'Expression over this node\'s own typed outputs, e.g. '
                  'nodes.this.status == "failure"',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => _emitRetry(),
          ),
          if (_retryIncomplete) ...[
            const SizedBox(height: 8),
            Text(
              'Max attempts, From and When are all required -- an incomplete '
              'retry block is not saved.',
              key: NodePropertyPanel.retryIncompleteWarningKey,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }

  // AC-002: sub-pipeline reference field for pipeline nodes, bound to the
  // YAML `pipeline:` key. Per OQ-004 the editor does not block save on a
  // missing reference — startup validation (REQ-PIPELINE-010) is the
  // authoritative check — so this is a plain text field with a hint only.
  Widget _pipelineRefField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: TextField(
        key: NodePropertyPanel.pipelineRefFieldKey,
        controller: _pipelineRefCtrl,
        decoration: const InputDecoration(
          label: Text('Pipeline', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          helperText: 'Sub-pipeline id to invoke',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (_) => _emitPipelineRef(),
      ),
    );
  }

  // REQ-UI-042: authoring surface for a node's REQ-PIPELINE-021 `when` gate. A
  // config-key dropdown (sourced from `.artalized/config.json`), a
  // type-filtered operator, and a type-aware value input compose the gate; an
  // empty config renders a disabled dropdown and an inline hint.
  Widget _conditionalExecutionSection() {
    final labelColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      key: NodePropertyPanel.conditionalSectionKey,
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Conditional execution',
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: labelColor),
          ),
          const SizedBox(height: 8),
          if (_configKeysLoading)
            const SizedBox(
              height: 4,
              child: LinearProgressIndicator(),
            )
          else ...[
            _whenKeyDropdown(),
            if (_configKeys.isEmpty && _whenKey == null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  key: NodePropertyPanel.whenDisabledHintKey,
                  'No config keys defined — edit `.artalized/config.json`',
                  style: TextStyle(fontSize: AppTypeScale.label.fontSize, color: labelColor),
                ),
              ),
            if (_whenKey != null) ...[
              const SizedBox(height: 8),
              _whenOperatorInput(),
              // A boolean key's operator ("is true" / "is false") already
              // states the whole gate, so no value input follows it.
              if (_effectiveWhenType() != ConfigKeyType.boolean) ...[
                const SizedBox(height: 8),
                _whenValueInput(),
              ],
              const SizedBox(height: 8),
              _whenFalseDropdown(),
            ],
          ],
        ],
      ),
    );
  }

  // REQ-PIPELINE-086: `when_false: prune | continue` selector. Enabled only
  // while a `when` gate is set (this widget is only reached from inside the
  // `_whenKey != null` branch above) -- there is nothing to attach the
  // sibling field to otherwise, mirroring the engine's own "when_false
  // requires when" startup refusal.
  Widget _whenFalseDropdown() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: InputDecorator(
        decoration: const InputDecoration(
          label: Text('On skip', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          helperText: 'Prune: also skip every downstream node. Continue: '
              'skip only this node and let downstream nodes run.',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        isEmpty: _whenFalseValue == null,
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: NodePropertyPanel.whenFalseDropdownKey,
            value: _whenFalseValue,
            isDense: true,
            isExpanded: true,
            hint: const Text('prune (default)'),
            onChanged: _writeWhenFalse,
            items: const [
              DropdownMenuItem<String>(value: 'prune', child: Text('prune')),
              DropdownMenuItem<String>(value: 'continue', child: Text('continue')),
            ],
          ),
        ),
      ),
    );
  }

  // AC-001: the fan-out construct editors — Dynamic toggle, Policy dropdown,
  // and Items list. The Items editor is hidden while Dynamic is on because the
  // two are mutually exclusive (REQ-PIPELINE-017 AC-001).
  List<Widget> _fanOutFields() {
    final fields = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: SwitchListTile(
          key: NodePropertyPanel.dynamicSwitchKey,
          contentPadding: EdgeInsets.zero,
          title: const Text('Dynamic'),
          subtitle: const Text(
            'Spawn one branch per line of the upstream output at runtime, '
            'instead of a fixed item list.',
          ),
          value: _dynamicValue,
          onChanged: _onDynamicToggled,
        ),
      ),
    ];
    if (_dynamicConflict) {
      fields.add(Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Text(
          'Remove all items before switching to dynamic — a fan-out cannot '
          'declare both an item list and dynamic spawning.',
          key: NodePropertyPanel.dynamicConflictKey,
          style: TextStyle(
            color: Theme.of(context).colorScheme.error,
            fontSize: AppTypeScale.label.fontSize,
          ),
        ),
      ));
    }
    fields.add(_policyDropdown());
    if (!_dynamicValue) {
      fields.add(_itemsEditor());
    }
    return fields;
  }

  Widget _policyDropdown() {
    const policies = ['fail_fast', 'partial_success'];
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: InputDecorator(
        decoration: const InputDecoration(
          label: Text('Policy', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: OutlineInputBorder(),
          isDense: true,
        ),
        isEmpty: _policyValue == null,
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: NodePropertyPanel.policyDropdownKey,
            value: _policyValue,
            isDense: true,
            isExpanded: true,
            onChanged: (value) {
              setState(() => _policyValue = value);
              _emitFanOut('policy');
            },
            items: policies
                .map((p) => DropdownMenuItem<String>(value: p, child: Text(p)))
                .toList(),
          ),
        ),
      ),
    );
  }

  static String _typeLabel(ConfigKeyType type) => switch (type) {
        ConfigKeyType.boolean => 'boolean',
        ConfigKeyType.number => 'number',
        ConfigKeyType.string => 'string',
      };

  // Entries are labelled with the `config.` namespace they are written with
  // (`config.min_score (number)`) so the dropdown matches the composed
  // expression, the saved YAML, and the canvas badge tooltip, and signals that
  // the keys come from the workspace config even once the empty-state hint is
  // gone. The item value stays the bare key — only the label is namespaced.
  Widget _whenKeyDropdown() {
    final keys = _configKeys.keys.toList()..sort();
    final items = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(
        value: null,
        child: Text('None (always run)'),
      ),
      for (final key in keys)
        DropdownMenuItem<String?>(
          value: key,
          child: Text('config.$key (${_typeLabel(_configKeys[key]!)})'),
        ),
    ];
    // Keep an out-of-config selected key visible so an existing gate is never
    // silently dropped when the config no longer declares its key.
    if (_whenKey != null && !_configKeys.containsKey(_whenKey)) {
      items.add(DropdownMenuItem<String?>(
        value: _whenKey,
        child: Text('config.${_whenKey!} (${_typeLabel(_effectiveWhenType())})'),
      ));
    }
    final enabled = _configKeys.isNotEmpty || _whenKey != null;
    return InputDecorator(
      decoration: InputDecoration(
        label: Text('Config key', maxLines: 2, softWrap: true),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: const OutlineInputBorder(),
        isDense: true,
        enabled: enabled,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          key: NodePropertyPanel.whenKeyDropdownKey,
          value: _whenKey,
          isDense: true,
          isExpanded: true,
          onChanged: enabled ? _onWhenKeyChanged : null,
          items: items,
        ),
      ),
    );
  }

  void _onWhenKeyChanged(String? key) {
    setState(() {
      _whenKey = key;
      if (key != null) {
        // Reset the operator/value to sane defaults for the new key's type.
        _whenOperator = WhenOperator.equals;
        _whenBoolValue = true;
        _whenValueCtrl.text = '';
        final loadedType = _configKeys[key];
        if (loadedType != null) _whenFallbackType = loadedType;
      }
    });
    _emitWhenUpdate();
  }

  // The operator control. A boolean key states its gate polarity directly —
  // "is true" (the bare `config.<key>` truthy gate) or "is false"
  // (`config.<key> == false`) — so the operator alone always describes the
  // saved expression and no value input follows. String/number keys offer the
  // six comparators against the literal in the value input.
  Widget _whenOperatorInput() {
    if (_effectiveWhenType() == ConfigKeyType.boolean) {
      return InputDecorator(
        decoration: const InputDecoration(
          label: Text('Operator', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: OutlineInputBorder(),
          isDense: true,
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<bool>(
            key: NodePropertyPanel.whenOperatorDropdownKey,
            value: _whenBoolValue,
            isDense: true,
            isExpanded: true,
            onChanged: (value) {
              if (value == null) return;
              setState(() => _whenBoolValue = value);
              _emitWhenUpdate();
            },
            items: const [
              DropdownMenuItem<bool>(value: true, child: Text('is true')),
              DropdownMenuItem<bool>(value: false, child: Text('is false')),
            ],
          ),
        ),
      );
    }
    return InputDecorator(
      decoration: const InputDecoration(
        label: Text('Operator', maxLines: 2, softWrap: true),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: OutlineInputBorder(),
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<WhenOperator>(
          key: NodePropertyPanel.whenOperatorDropdownKey,
          value: _whenOperator,
          isDense: true,
          isExpanded: true,
          onChanged: (value) {
            if (value == null) return;
            setState(() => _whenOperator = value);
            _emitWhenUpdate();
          },
          items: WhenOperator.values
              .map((op) => DropdownMenuItem<WhenOperator>(
                    value: op,
                    child: Text(op.symbol),
                  ))
              .toList(),
        ),
      ),
    );
  }

  // The literal input for string/number keys — a numeric keyboard for number,
  // free text for string. Boolean keys render no value input: their polarity
  // is carried by the operator itself.
  Widget _whenValueInput() {
    final isNumber = _effectiveWhenType() == ConfigKeyType.number;
    return TextField(
      key: NodePropertyPanel.whenValueFieldKey,
      controller: _whenValueCtrl,
      keyboardType: isNumber
          ? const TextInputType.numberWithOptions(decimal: true, signed: true)
          : null,
      decoration: const InputDecoration(
        label: Text('Value', maxLines: 2, softWrap: true),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (_) => _emitWhenUpdate(),
    );
  }


  // Add / remove / drag-reorder list editor for the fan-out `items:` field
  // (OQ-001 resolution: a list editor, not chips or a multi-line field).
  Widget _itemsEditor() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        key: NodePropertyPanel.itemsSectionKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Items', style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          if (_itemCtrls.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Text(
                'No items — add one below.',
                style: TextStyle(
                  fontSize: AppTypeScale.label.fontSize,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: _itemCtrls.length,
              onReorder: _onReorderItems,
              itemBuilder: (context, index) => _itemRow(index),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: NodePropertyPanel.addItemKey,
              onPressed: _onAddItem,
              icon: const Icon(Icons.add, size: 18),
              label: Text('Add item'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _itemRow(int index) {
    return Padding(
      key: _itemKeys[index],
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: const Padding(
              padding: EdgeInsets.only(right: AppSpacing.xs),
              child: Icon(Icons.drag_handle, size: 18),
            ),
          ),
          Expanded(
            child: TextField(
              key: NodePropertyPanel.itemFieldKey(index),
              controller: _itemCtrls[index],
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => _emitFanOut('items'),
            ),
          ),
          IconButton(
            key: NodePropertyPanel.removeItemKey(index),
            icon: const Icon(Icons.remove_circle_outline, size: 18),
            onPressed: () => _onRemoveItem(index),
            tooltip: AppTooltips.editor.removeFanOutItem,
          ),
        ],
      ),
    );
  }

  // REQ-UI-026 AC-001/AC-002: model alias dropdown. Shows a loading indicator
  // while the config is being read. When models is empty (missing/no config)
  // the control is disabled and the inline hint is shown (AC-002). When models
  // are available, selects the current alias or shows no selection (AC-003).
  Widget _modelDropdown() {
    if (_modelsLoading) {
      return const Padding(
        padding: EdgeInsets.only(bottom: AppSpacing.md),
        child: SizedBox(
          height: 56,
          child: Center(child: LinearProgressIndicator()),
        ),
      );
    }

    final hasModels = _availableModels.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Tooltip(
            message: AppTooltips.propertiesPanel.model,
            child: InputDecorator(
              decoration: InputDecoration(
                label: Text('Model', maxLines: 2, softWrap: true),
                floatingLabelBehavior: FloatingLabelBehavior.always,
                border: const OutlineInputBorder(),
                isDense: true,
                enabled: hasModels,
              ),
              isEmpty: _selectedModel == null,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  key: NodePropertyPanel.modelDropdownKey,
                  value: _selectedModel,
                  isDense: true,
                  isExpanded: true,
                  hint: const Text(''),
                  disabledHint: null,
                  onChanged: hasModels
                      ? (value) {
                          setState(() => _selectedModel = value);
                          _emitUpdate('model');
                        }
                      : null,
                  items: _availableModels
                      .map((key) => DropdownMenuItem<String>(
                            value: key,
                            child: Text(key),
                          ))
                      .toList(),
                ),
              ),
            ),
          ),
          if (!hasModels)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: GestureDetector(
                key: NodePropertyPanel.modelDisabledHintKey,
                // The hint text is a clickable link on platforms that
                // support file:// URLs (AC-002); on web it renders as plain
                // text since file:// is not a navigable scheme in a browser.
                child: Text(
                  'No models configured — edit `.artalized/config.json`',
                  style: TextStyle(
                    fontSize: AppTypeScale.label.fontSize,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // REQ-PIPELINE-078 AC-006: first link in the context-mode chain --
  // fresh (default, a new AI-tool session) or shared (resume a prior
  // session). Selecting "shared" reveals the base-session kind dropdown
  // below it.
  // Whether the selected mode builds on an earlier session, and so needs a
  // base-session choice: `shared` extends it, `fork` copies it.
  bool get _continuesSession => _contextMode == 'shared' || _contextMode == 'fork';

  static String _seededContextMode(String? context) =>
      (context == 'shared' || context == 'fork') ? context! : 'fresh';

  Widget _contextModeDropdown() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: InputDecorator(
        decoration: const InputDecoration(
          label: Text('Context', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: OutlineInputBorder(),
          isDense: true,
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: NodePropertyPanel.contextModeDropdownKey,
            value: _contextMode,
            isDense: true,
            isExpanded: true,
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _contextMode = value;
                if (!_continuesSession) {
                  _specificBase = false;
                  _selectedBaseNodeId = null;
                }
              });
              _emitUpdate('context');
            },
            items: const [
              DropdownMenuItem(value: 'fresh', child: Text('fresh')),
              DropdownMenuItem(value: 'shared', child: Text('shared')),
              DropdownMenuItem(value: 'fork', child: Text('fork')),
            ],
          ),
        ),
      ),
    );
  }

  // REQ-PIPELINE-078 AC-006: second link -- which prior session a `shared`
  // node resumes. "chained" is the omitted-field/`predecessor` default (the
  // first declared upstream); "specific" reveals the upstream-agent-node
  // dropdown below it. No free-text entry is offered for either kind --
  // "specific" always resolves through the dropdown built from the node's
  // own valid upstream agent nodes ([_baseSessionNodeDropdown]).
  Widget _baseSessionKindDropdown() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: InputDecorator(
        decoration: const InputDecoration(
          label: Text('Base session', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: OutlineInputBorder(),
          isDense: true,
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<bool>(
            key: NodePropertyPanel.baseSessionKindDropdownKey,
            value: _specificBase,
            isDense: true,
            isExpanded: true,
            onChanged: widget.upstreamAgentNodes.isEmpty
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() {
                      _specificBase = value;
                      if (!_specificBase) _selectedBaseNodeId = null;
                    });
                    _emitUpdate('base-session-kind');
                  },
            items: const [
              DropdownMenuItem(value: false, child: Text('chained')),
              DropdownMenuItem(value: true, child: Text('specific')),
            ],
          ),
        ),
      ),
    );
  }

  // REQ-PIPELINE-078 AC-006: third link -- the specific upstream agent node
  // to resume, from [widget.upstreamAgentNodes] only (no free-text
  // fallback, even for a node the dropdown cannot offer -- AC-006 states
  // this absence as an assertable property, not an incidental omission).
  Widget _baseSessionNodeDropdown() {
    final options = widget.upstreamAgentNodes;
    final hasOptions = options.isNotEmpty;
    final value = options.any((n) => n.mapKey == _selectedBaseNodeId)
        ? _selectedBaseNodeId
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: InputDecorator(
        decoration: InputDecoration(
          label: Text('Base node', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: const OutlineInputBorder(),
          isDense: true,
          enabled: hasOptions,
        ),
        isEmpty: value == null,
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: NodePropertyPanel.baseSessionNodeDropdownKey,
            value: value,
            isDense: true,
            isExpanded: true,
            hint: const Text(''),
            onChanged: hasOptions
                ? (selected) {
                    setState(() => _selectedBaseNodeId = selected);
                    _emitUpdate('base-session-node');
                  }
                : null,
            items: options
                .map((n) => DropdownMenuItem<String>(
                      value: n.mapKey,
                      child: Text(n.displayName),
                    ))
                .toList(),
          ),
        ),
      ),
    );
  }

  // REQ-UI-139 AC-001: the instruction-source control and the active source's
  // field. "Contract" keeps the contract-bound field; "Prompt text" swaps it
  // for the multi-line prompt textarea; "Prompt file" for a file reference
  // with the Pick file picker.
  List<Widget> _promptSourceFields() => [
        _agentModeSwitch(),
        ...switch (_promptSource) {
          AgentPromptSource.promptText => [_promptField()],
          AgentPromptSource.promptFile => [
              _promptFileField(),
              ..._openScriptAction(promptFile: true),
            ],
          AgentPromptSource.contract => [
              KeyedSubtree(
                key: NodePropertyPanel.contractFieldMarkerKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_contractField(), ..._openSkillAction()],
                ),
              ),
            ],
        },
      ];

  Widget _removedTypeNotice() {
    final status = context.tokens.status;
    final script = widget.node.script;
    return Container(
      key: NodePropertyPanel.removedTypeNoticeKey,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      color: status.waitingForHuman.withValues(alpha: 0.12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${scriptWithContextRemovedMessage(widget.node.mapKey)}. '
            'The server refuses the pipeline until this node is replaced.',
            style: AppTypeScale.body.copyWith(color: status.waitingText),
          ),
          if (script != null) ...[
            const SizedBox(height: AppSpacing.sm),
            SelectableText(script, style: AppTypeScale.identifier),
          ],
          // An agent node has no routing block, so the replacement still needs
          // one manual step the button cannot take without losing content.
          if (widget.node.outputs != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'An agent node has no output routing. Replace the outputs block '
              'in the YAML view as well.',
              style: AppTypeScale.body.copyWith(color: status.waitingText),
            ),
          ],
          if (!widget.readOnly) ...[
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton(
              key: NodePropertyPanel.replaceRemovedTypeKey,
              onPressed: _replaceRemovedType,
              child: const Text('Replace with agent node'),
            ),
          ],
        ],
      ),
    );
  }

  void _replaceRemovedType() {
    final replaced = widget.node.withRemovedTypeReplaced();
    setState(() {
      _promptSource = AgentPromptSource.promptFile;
      _promptFileCtrl.text = replaced.promptFile ?? '';
      _scriptCtrl.clear();
    });
    widget.onUpdate(replaced);
  }

  // REQ-UI-139 AC-001: one three-way instruction-source control for
  // agent nodes, replacing REQ-UI-037's two-option switch. "Contract" binds
  // the agent to one workflow via its contract; "Prompt text" carries the
  // instructions directly in the pipeline YAML (`prompt:`); "Prompt file"
  // names a file whose contents the engine reads as the prompt
  // (`prompt_file:`). Switching modes keeps the left mode's value so
  // returning to it restores what was authored; only the active mode's key
  // is saved.
  //
  // REQ-UI-068 AC-005 dropped the misleading "pack" noun from this option's
  // label; "Contract" names the YAML key the mode writes, and the Contract
  // field's own helper text (see [_contractField]) spells out the "one
  // workflow, from an installed pack" relationship.
  static const double _agentModeRowMinWidth = 240;

  Widget _agentModeSwitch() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: LayoutBuilder(
        builder: (context, constraints) => SegmentedButton<AgentPromptSource>(
          // Three labels do not fit side by side in a narrow inspector.
          direction: constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(_agentModeRowMinWidth)
              ? Axis.vertical
              : Axis.horizontal,
          style: SegmentedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            textStyle: AppTypeScale.label,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
          ),
        key: NodePropertyPanel.agentModeSwitchKey,
        segments: [
          ButtonSegment<AgentPromptSource>(
            value: AgentPromptSource.contract,
            label: const Text('Contract'),
            tooltip: AppTooltips.propertiesPanel.contractMode,
          ),
          ButtonSegment<AgentPromptSource>(
            value: AgentPromptSource.promptText,
            label: const Text('Prompt text'),
            tooltip: AppTooltips.propertiesPanel.promptTextMode,
          ),
          ButtonSegment<AgentPromptSource>(
            value: AgentPromptSource.promptFile,
            label: const Text('Prompt file'),
            tooltip: AppTooltips.propertiesPanel.promptFileMode,
          ),
        ],
        selected: {_promptSource},
        showSelectedIcon: false,
        onSelectionChanged: (selection) => _switchAgentMode(selection.first),
      ),
      ),
    );
  }

  // REQ-UI-139 AC-001: only the selected mode changes. The other modes'
  // controllers keep their text so cycling back restores what was authored;
  // [_emitUpdate] decides which single key reaches the model.
  void _switchAgentMode(AgentPromptSource source) {
    if (source == _promptSource) return;
    setState(() => _promptSource = source);
    _emitUpdate('agent-mode');
  }

  // bug-003: agent nodes require an instruction source — a contract, prompt
  // text or a prompt file. The engine's Fail Fast startup check rejects a
  // neither-set node, so the active mode's field surfaces a required-error
  // inline instead of letting the gap go unnoticed until the run fails in the
  // monitor. Returns null while the active field has text.
  String? get _agentInstructionSourceError {
    final active = _promptSourceController(_promptSource).text;
    if (active.trim().isNotEmpty) return null;
    return switch (_promptSource) {
      AgentPromptSource.contract => 'Required: set a contract',
      AgentPromptSource.promptText => 'Required: enter a prompt',
      AgentPromptSource.promptFile => 'Required: pick a prompt file',
    };
  }

  // REQ-UI-068 AC-004: whether the Contract field's current text names a
  // contract absent from the workspace's loaded list. `false` whenever the
  // field is empty, the list has not finished loading, or no
  // `onLoadContracts` was ever wired (so callers that opt out of the
  // dropdown -- e.g. existing tests -- never see a spurious warning).
  bool get _contractIsUnknown {
    final text = _contractCtrl.text.trim();
    if (text.isEmpty) return false;
    if (!_contractsLoaded) return false;
    return !_availableContracts.any((c) => c.name == text);
  }

  // bug-003: dedicated contract editor for agent (workflow) nodes so the
  // required-error can render inline. Agent router nodes keep the plain
  // [_textField] variant — the neither-set rule is agent-specific.
  //
  // REQ-UI-068 AC-001/AC-002/AC-003: when [NodePropertyPanel.onLoadContracts]
  // is wired, renders as a [RawAutocomplete] over [_contractCtrl] so the
  // existing controller-driven seeding/emit logic needs no restructuring:
  // typing filters the workspace's contracts by substring match on name
  // (AC-003), each option shows its name and description (AC-002), and
  // selecting one writes the name into [_contractCtrl] the same way typing
  // does. AC-004: an unrecognised value is never cleared -- it stays exactly
  // as typed/loaded -- and a warning affordance appears next to it instead.
  // REQ-UI-109: opens the contract's context.md in the skill editor. The ref
  // is sent as authored; REQ-UI-117: with the pipeline's binding context the
  // server resolves it exactly as the engine does.
  List<Widget> _openSkillAction() {
    final workspace = widget.skillWorkspacePath;
    final skillRef = _contractCtrl.text.trim();
    if (workspace == null ||
        workspace.isEmpty ||
        skillRef.isEmpty ||
        maybeSkillApiService(context) == null) {
      return const [];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: NodePropertyPanel.openSkillKey,
            icon: const Icon(Icons.description_outlined),
            label: const Text('Open skill'),
            onPressed: () => SkillEditorScreen.open(
              context,
              workspace: workspace,
              skillRef: skillRef,
              binding: widget.skillBinding,
            ),
          ),
        ),
      ),
    ];
  }

  // REQ-UI-118: opens the node's script, or an agent node's prompt file
  // (REQ-UI-139), in the read-only viewer. Shown only when the value is
  // a file reference: an inline script body has nothing to open and stays
  // visible in the script field, while `prompt_file:` is always a file. The
  // ref is sent as authored, resolved by the server as the engine resolves it.
  // Reads the live field text, so an edit is honoured once typed.
  List<Widget> _openScriptAction({bool promptFile = false}) {
    final workspace = widget.skillWorkspacePath;
    final scriptRef = (promptFile ? _promptFileCtrl : _scriptCtrl).text.trim();
    final isFile = promptFile
        ? scriptRef.isNotEmpty
        : isScriptFileReference(scriptRef);
    if (workspace == null ||
        workspace.isEmpty ||
        !isFile ||
        maybeScriptApiService(context) == null) {
      return const [];
    }
    return [
      Padding(
        key: NodePropertyPanel.openScriptActionKey,
        padding: const EdgeInsets.only(bottom: AppSpacing.md),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: NodePropertyPanel.openScriptKey,
            icon: const Icon(Icons.code),
            label: Text(promptFile ? 'Open prompt file' : 'Open script'),
            onPressed: () => ScriptViewerScreen.open(
              context,
              workspace: workspace,
              scriptRef: scriptRef,
              isPromptFile: promptFile,
            ),
          ),
        ),
      ),
    ];
  }

  Widget _contractField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      // REQ-UI-066 AC-002: the field already carries an always-visible
      // `helperText` explaining the concept (below), so — matching the
      // Auto-start / Interactive switch precedent — no additional hover
      // Tooltip wraps it; only the string itself is centralized in the
      // registry for AC-003.
      child: RawAutocomplete<ContractInfo>(
        textEditingController: _contractCtrl,
        focusNode: _contractFocusNode,
        optionsBuilder: (TextEditingValue value) {
          final query = value.text.trim().toLowerCase();
          if (query.isEmpty) return _availableContracts;
          return _availableContracts.where(
            (c) => c.name.toLowerCase().contains(query),
          );
        },
        displayStringForOption: (c) => c.name,
        onSelected: (c) {
          _contractCtrl.text = c.name;
          setState(() {});
          _emitUpdate('contract');
        },
        fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
          return TextField(
            controller: controller,
            focusNode: focusNode,
            decoration: InputDecoration(
              label: Text('Contract', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              helperText: AppTooltips.propertiesPanel.contract,
              helperMaxLines: 2,
              border: const OutlineInputBorder(),
              isDense: true,
              errorText: _agentInstructionSourceError,
              suffixIcon: _contractsLoading
                  ? const Padding(
                      padding: EdgeInsets.all(AppSpacing.md),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : _contractIsUnknown
                      ? Tooltip(
                          key: NodePropertyPanel.contractUnknownWarningKey,
                          message:
                              "Contract '${_contractCtrl.text.trim()}' was "
                              'not found in the workspace. The value is '
                              'kept as-is.',
                          triggerMode: TooltipTriggerMode.tap,
                          showDuration: const Duration(seconds: 8),
                          child: Icon(
                            Icons.warning_amber_outlined,
                            size: 18,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        )
                      : null,
            ),
            onChanged: (_) {
              // setState re-derives the required-error and unknown-contract
              // warning as the user types.
              setState(() {});
              _emitUpdate('contract');
            },
          );
        },
        optionsViewBuilder: (context, onSelected, options) {
          final entries = options.toList();
          return Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
                child: ListView.builder(
                  key: NodePropertyPanel.contractOptionsKey,
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return ListTile(
                      dense: true,
                      title: Text(entry.name),
                      subtitle: entry.description.isEmpty
                          ? null
                          : Text(
                              entry.description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      onTap: () => onSelected(entry),
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // REQ-UI-028 AC-003 / REQ-UI-067 AC-001/AC-002: the Input field, the sole
  // audited field using [ReferenceInsertionMode.wholeField] -- its whole
  // value *is* one reference. Given its own builder (rather than a flag on
  // [_textField], which Name / Max Concurrent Runs / the agent router node's
  // Contract also share and none of which is reference-accepting) so the
  // audit boundary is visible at the call site. A node suggestion inserts
  // the field's native `<node-id>.<channel>` storage form
  // ([ReferenceSuggestion.bareForm]), never the wrapped `${nodes....}`
  // literal -- see [_storedInputRef]'s double-wrap-trap note.
  Widget _inputField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Tooltip(
        message: AppTooltips.propertiesPanel.input,
        child: ReferenceAutocompleteField(
          controller: _inputCtrl,
          focusNode: _inputFocusNode,
          suggestions: widget.referenceSuggestions,
          mode: ReferenceInsertionMode.wholeField,
          // A pick sets `_inputCtrl`'s value programmatically, which does not
          // itself invoke the field's `onChanged` below (Flutter only calls
          // `onChanged` for user-driven edits) -- this is the hook that
          // persists a picked reference to the node.
          onReferenceInserted: (_) => _emitUpdate('input'),
          fieldBuilder: (context, controller, focusNode) => TextField(
            controller: controller,
            focusNode: focusNode,
            decoration: const InputDecoration(
              label: Text('Input', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (_) => _emitUpdate('input'),
          ),
        ),
      ),
    );
  }

  // REQ-UI-037 AC-002: multi-line prompt editor for inline-prompt mode.
  // Starts at ~8 visible lines and grows vertically with content; accepts
  // `${...}` references as plain text (referent resolution happens at
  // runtime — no inline preview in v1). REQ-UI-067: wrapped in
  // [ReferenceInsertionMode.inlineToken] -- a reference is one token
  // embedded in prose here, not the field's whole value.
  Widget _promptField() {
    // Re-derives the required-error (bug-003) and persists the field,
    // shared by both a typed edit (`onChanged`) and a picked suggestion
    // (`onReferenceInserted`) -- a pick sets the controller's value
    // programmatically, which does not itself invoke `onChanged`.
    void handlePromptChanged() {
      setState(() {});
      _emitUpdate('prompt');
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Tooltip(
        message: AppTooltips.propertiesPanel.prompt,
        child: ReferenceAutocompleteField(
          controller: _promptCtrl,
          focusNode: _promptFocusNode,
          suggestions: widget.referenceSuggestions,
          mode: ReferenceInsertionMode.inlineToken,
          onReferenceInserted: (_) => handlePromptChanged(),
          fieldBuilder: (context, controller, focusNode) => TextField(
            key: NodePropertyPanel.promptFieldKey,
            controller: controller,
            focusNode: focusNode,
            keyboardType: TextInputType.multiline,
            minLines: 8,
            maxLines: null,
            decoration: InputDecoration(
              label: Text('Prompt', maxLines: 2, softWrap: true),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              alignLabelWithHint: true,
              helperText: r'Supports ${...} references, resolved at runtime.',
              border: const OutlineInputBorder(),
              isDense: true,
              // bug-003: required-error while the prompt is empty (hides the
              // helper text until an instruction source is provided).
              errorText: _agentInstructionSourceError,
            ),
            onChanged: (_) => handlePromptChanged(),
          ),
        ),
      ),
    );
  }

  // REQ-UI-027 AC-001/AC-002/AC-003: shared multi-line "Additional Context"
  // editor used by both agent (workflow) and agent router nodes. It renders a
  // soft-wrapping, vertically-resizable textarea (default ~8 lines, full panel
  // width) with an Expand button beside the label that opens a wide modal. The
  // persisted value stays a single string with newlines preserved verbatim
  // (AC-004) — no schema or contract change.
  Widget _additionalContextField() {
    final labelColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: AppTooltips.propertiesPanel.additionalContext,
                  child: Text(
                    'Additional Context',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: labelColor),
                  ),
                ),
              ),
              IconButton(
                key: NodePropertyPanel.additionalContextExpandKey,
                icon: const Icon(Icons.open_in_full, size: 18),
                tooltip: AppTooltips.editor.expandAdditionalContext,
                visualDensity: VisualDensity.compact,
                onPressed: _openAdditionalContextModal,
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: _additionalContextHeight,
            // REQ-UI-067: wrapped in ReferenceInsertionMode.inlineToken -- a
            // reference is one token embedded in prose here, not the
            // field's whole value. The constraining SizedBox stays the
            // outer widget so the overlay anchors against the field's own
            // bounds rather than the field's layout changing.
            child: ReferenceAutocompleteField(
              controller: _additionalContextCtrl,
              focusNode: _additionalContextFocusNode,
              suggestions: widget.referenceSuggestions,
              mode: ReferenceInsertionMode.inlineToken,
              // A pick sets the controller's value programmatically, which
              // does not itself invoke `onChanged` below -- this hook
              // persists the picked reference to the node.
              onReferenceInserted: (_) => _emitUpdate('additional-context'),
              fieldBuilder: (context, controller, focusNode) => TextField(
                key: NodePropertyPanel.additionalContextFieldKey,
                controller: controller,
                focusNode: focusNode,
                keyboardType: TextInputType.multiline,
                // expands: true fills the resizable SizedBox height; content
                // scrolls vertically inside once it overflows. minLines/maxLines
                // must both be null for expands to be legal.
                minLines: null,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                  hintText: 'Extra context passed to the node at runtime',
                ),
                onChanged: (_) => _emitUpdate('additional-context'),
              ),
            ),
          ),
          _additionalContextResizeHandle(),
        ],
      ),
    );
  }

  // REQ-UI-027 AC-001: drag-to-resize affordance for the Additional Context
  // textarea. Flutter web renders its own canvas, so the browser's native
  // textarea resize corner is unavailable; this handle mutates the field's
  // height directly, clamped between a minimum and maximum.
  Widget _additionalContextResizeHandle() {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        key: NodePropertyPanel.additionalContextResizeKey,
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) {
          setState(() {
            _additionalContextHeight =
                (_additionalContextHeight + details.delta.dy).clamp(
              _additionalContextMinHeight,
              _additionalContextMaxHeight,
            );
          });
        },
        child: SizedBox(
          height: 16,
          width: double.infinity,
          child: Icon(
            Icons.drag_handle,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  // REQ-UI-027 AC-002: expand the Additional Context into a wide modal editor.
  // The modal (a self-contained widget that owns its own controller so it
  // survives the dialog's close animation) edits a scratch copy of the field's
  // text; "Done" returns the edited text and commits it back into the field,
  // "Cancel" returns null and discards the modal's edits.
  Future<void> _openAdditionalContextModal() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _AdditionalContextModal(
        initialText: _additionalContextCtrl.text,
        referenceSuggestions: widget.referenceSuggestions,
      ),
    );
    if (result != null && mounted) {
      _additionalContextCtrl.text = result;
      _emitUpdate('additional-context');
    }
  }

  // REQ-UI-033 AC-002: "Interactive" toggle for script/agent nodes. Enabling
  // it persists `interactive: true` (REQ-PIPELINE-027 schema); disabling it
  // removes the field entirely so the YAML falls back to the implicit
  // `false` default rather than writing `interactive: false`.
  Widget _interactiveSwitch() {
    // The panel's outer Container carries a background decoration; a bare
    // ListTile would paint its ink/background on that DecoratedBox and be
    // clipped. A transparent Material gives the SwitchListTile its own
    // Material ancestor without altering the panel's appearance.
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      // The transparent Material gives the ListTile its own ink surface: the
      // panel's decorated Container otherwise hides ink splashes, which newer
      // Flutter versions flag as a framework assertion in debug builds.
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile(
          key: NodePropertyPanel.interactiveSwitchKey,
          contentPadding: EdgeInsets.zero,
          // REQ-UI-098 AC-002 (bug-007): the row states its value as Yes/No
          // in words, matching the run monitor's Interactive row and the
          // card's "Interactive: Yes" line, rather than relying on the
          // switch thumb alone.
          title: Row(
            children: [
              const Expanded(child: Text('Interactive')),
              Text(
                yesNo(_interactiveValue),
                key: NodePropertyPanel.interactiveValueKey,
              ),
            ],
          ),
          subtitle: Text(AppTooltips.propertiesPanel.interactive),
          value: _interactiveValue,
          onChanged: (value) {
            setState(() => _interactiveValue = value);
            _emitUpdate('interactive');
          },
        ),
      ),
    );
  }

  // REQ-UI-022 AC-001: Script text field with an optional "Pick file..." button.
  Widget _scriptFieldWithPicker() {
    return _fieldWithPicker(
      controller: _scriptCtrl,
      label: 'Script',
      helperText: null,
      updateReason: 'script',
      pickReason: 'script-pick',
    );
  }

  // REQ-UI-139: the agent prompt-file field reuses the script field's
  // picker behaviour, bound to its own controller.
  Widget _promptFileField() {
    return _fieldWithPicker(
      controller: _promptFileCtrl,
      label: 'Prompt file',
      helperText: 'Pack address of a file whose contents become the prompt',
      updateReason: 'prompt-file',
      pickReason: 'prompt-file-pick',
      fieldKey: NodePropertyPanel.promptFileFieldKey,
      errorText: _agentInstructionSourceError,
    );
  }

  Widget _fieldWithPicker({
    required TextEditingController controller,
    required String label,
    required String? helperText,
    required String updateReason,
    required String pickReason,
    Key? fieldKey,
    String? errorText,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              key: fieldKey,
              controller: controller,
              decoration: InputDecoration(
                label: Text(label, maxLines: 2, softWrap: true),
                floatingLabelBehavior: FloatingLabelBehavior.always,
                helperText: helperText,
                helperMaxLines: 3,
                errorText: errorText,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) {
                // REQ-UI-118: the Open action follows the field text.
                setState(() {});
                _emitUpdate(updateReason);
              },
            ),
          ),
          if (widget.onBrowseScript != null) ...[
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: OutlinedButton(
                key: NodePropertyPanel.browseScriptKey,
                onPressed: () => _pickInto(controller, pickReason),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.lg,
                  ),
                ),
                child: const Text('Pick file…'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickInto(
      TextEditingController controller, String updateReason) async {
    final chosen = await widget.onBrowseScript?.call();
    if (chosen == null || !mounted) return;
    setState(() => controller.text = chosen);
    _emitUpdate(updateReason);
  }

  // REQ-UI-030: the run_lane field for start / entry-point watch nodes. Renders
  // the `run_lane` label with a trailing info affordance whose tooltip reveals
  // the "not a git branch" help text. Tap or hover triggers the tooltip so the
  // copy is reachable on both touch and pointer targets.
  Widget _runLaneField() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: TextField(
        controller: _runLaneCtrl,
        decoration: InputDecoration(
          label: Text('run_lane', maxLines: 2, softWrap: true),
          floatingLabelBehavior: FloatingLabelBehavior.always,
          border: const OutlineInputBorder(),
          isDense: true,
          suffixIcon: Tooltip(
            key: NodePropertyPanel.runLaneHelpKey,
            message: NodePropertyPanel.runLaneHelpText,
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 8),
            child: Icon(
              Icons.info_outline,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        onChanged: (_) => _emitUpdate('run_lane'),
      ),
    );
  }

  Widget _textField(
    String label,
    TextEditingController controller,
    String fieldKey, {
    Key? key,
    String? tooltip,
  }) {
    final field = TextField(
      key: key,
      controller: controller,
      decoration: InputDecoration(
        // REQ-UI-102 AC-8: at the inspector's 240px minimum width, a
        // single-line floating `labelText`
        // clips a longer label. A `label:` widget can wrap instead, so the
        // label is never cut off.
        label: Text(label, maxLines: 2, softWrap: true),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (_) => _emitUpdate(fieldKey),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: tooltip == null ? field : Tooltip(message: tooltip, child: field),
    );
  }

}

// REQ-UI-027 AC-002: the expand-to-fullscreen editor for the Additional Context
// field. It owns its own [TextEditingController] so the controller outlives the
// dialog's close animation (disposing it in the caller right after `pop`
// tears it down while the exit transition is still rebuilding the field).
// "Done" pops the edited text; "Cancel" pops null so the caller can tell an
// accepted empty string apart from a discarded edit.
class _AdditionalContextModal extends StatefulWidget {
  const _AdditionalContextModal({
    required this.initialText,
    required this.referenceSuggestions,
  });

  final String initialText;

  // REQ-UI-067: the expand modal is a second editing surface for the same
  // value with its own controller (see the class doc below), so the
  // suggestion list is threaded through as a constructor parameter from
  // `_openAdditionalContextModal` rather than shared with the panel's field.
  final List<ReferenceSuggestion> referenceSuggestions;

  @override
  State<_AdditionalContextModal> createState() =>
      _AdditionalContextModalState();
}

class _AdditionalContextModalState extends State<_AdditionalContextModal> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.of(context).size;
    final dialogWidth =
        mediaSize.width * 0.9 > 900 ? 900.0 : mediaSize.width * 0.9;
    return Dialog(
      key: NodePropertyPanel.additionalContextModalKey,
      insetPadding: const EdgeInsets.all(AppSpacing.xl),
      child: SizedBox(
        width: dialogWidth,
        height: mediaSize.height * 0.8,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Additional Context',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              // REQ-UI-067: the expand modal is a first-class audit member,
              // not an afterthought -- a user who expands to write a long
              // prompt must get the same reference-autocomplete assistance
              // as the inline panel field.
              Expanded(
                child: ReferenceAutocompleteField(
                  controller: _controller,
                  focusNode: _focusNode,
                  suggestions: widget.referenceSuggestions,
                  mode: ReferenceInsertionMode.inlineToken,
                  fieldBuilder: (context, controller, focusNode) => TextField(
                    key: NodePropertyPanel.additionalContextModalFieldKey,
                    controller: controller,
                    focusNode: focusNode,
                    keyboardType: TextInputType.multiline,
                    minLines: null,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    autofocus: true,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: NodePropertyPanel.additionalContextModalCancelKey,
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: NodePropertyPanel.additionalContextModalAcceptKey,
                    onPressed: () => Navigator.of(context).pop(_controller.text),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
