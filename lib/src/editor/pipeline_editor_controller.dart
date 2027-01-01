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
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';
import '../models/node_overlay.dart';
import '../models/review_report.dart';
import '../models/stub_run_report.dart';
import 'pipeline_editor_api_service.dart';
import 'pipeline_yaml_parser.dart';

// Outcome of a drag-to-link attempt (REQ-UI-016 AC-001/AC-003).
//
// - [created]: edge added; in-memory state and YAML updated.
// - [duplicate]: same (source, target) already exists; silent no-op.
// - [cycle]: edge would introduce a cycle (including self-loops); rejected
//   and [PipelineEditorController.linkError] is set so the screen can show
//   an inline error banner matching the YAML editor's validation UX.
// - [noState]: controller has not finished [PipelineEditorController.initialize].
// - [invalidTarget]: the target node does not accept incoming edges (e.g. a
//   start node — REQ-UI-029 AC-002); silent no-op.
enum LinkResult { created, duplicate, cycle, noState, invalidTarget }

// Human-readable cycle message — kept in one place so widget tests can match
// it without depending on a Flutter localization layer.
const String linkCycleErrorMessage =
    'Adding this edge would create a cycle in the pipeline.';

// REQ-UI-048: single command stack entry. Holds the [EditorPipelineState]
// snapshots taken before and after one YAML-mutating editor operation;
// undo restores [before], redo restores [after]. The optional
// [coalesceKey] marks rapid same-field bursts so consecutive entries
// with the same key collapse within the 300ms coalescing window.
class _UndoEntry {
  _UndoEntry({
    required this.before,
    required this.after,
    this.coalesceKey,
  });

  final EditorPipelineState before;
  final EditorPipelineState after;
  final String? coalesceKey;
}

// Manages the in-memory pipeline editing state.
// Loads from the server on [initialize], exposes mutation methods that update
// candidates immediately, and writes back via [save].
class PipelineEditorController extends ChangeNotifier {
  PipelineEditorController({
    required PipelineEditorApiService service,
    required this.workspace,
    String? pipelineConfig,
    this.projectId,
    DateTime Function()? clock,
  })  : _service = service,
        _pipelineConfig = pipelineConfig,
        _clock = clock ?? DateTime.now;

  final PipelineEditorApiService _service;
  final String workspace;
  String? _pipelineConfig;
  // The address of the document currently being edited — a `<pack>:<relative>`
  // pack address, a plain workspace-relative path, or null for an unsaved new
  // pipeline. Mutable (REQ-UI-079 AC-004): a successful [copyIntoWorkspace]
  // retargets it from the refused pack address to the newly written
  // workspace-relative copy.
  String? get pipelineConfig => _pipelineConfig;
  // REQ-UI-079: required only by [existingWorkspaceCopyTargets], which browses
  // the workspace by project id. Optional so no existing construction site
  // breaks; when null, [canCopyIntoWorkspace] is always false and the copy
  // offer is suppressed.
  final String? projectId;

  // Guards the fire-and-forget async review loop: `save()` and
  // `setSelectedNode()` kick off `runReview()` without awaiting it, so the
  // loop can still be mid-flight (awaiting the reviewer) when the widget is
  // torn down and the controller disposed. Calling `notifyListeners()` after
  // dispose throws, so the loop must bail out once disposed.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // The user can leave the editor while a load, save or copy still runs.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // REQ-UI-048: clock injected so tests can drive the coalescing window
  // deterministically without sleeping. Defaults to wall time.
  final DateTime Function() _clock;

  EditorPipelineState? _state;
  String _yamlText = '';
  String? _error;
  // REQ-UI-098 AC-005: the raw exception text for [_error], kept separate
  // so the screen can show a sentence with a Details affordance instead of
  // concatenating the raw error into the message.
  Object? _lastErrorDetails;
  String? _parseError;
  String? _linkError;
  String? _saveValidationError;
  // REQ-UI-079: non-null when the last save attempt was refused with code
  // `pack_is_first_party` (the server's own wording). Takes the place of
  // [_error] rather than accompanying it, so the screen renders exactly one
  // banner. Cleared by [dismissFirstPartyWriteRefusal], by a successful
  // [copyIntoWorkspace], or at the top of the next [save].
  String? _firstPartyWriteRefusal;
  // REQ-UI-079 AC-004: set once [copyIntoWorkspace] succeeds. Signals the
  // screen that [pipelineConfig] no longer names the registered pack
  // pipeline `widget.pipeline` resolves, so Run must be disabled until the
  // new workspace file is registered.
  bool _retargetedToWorkspaceCopy = false;
  // REQ-UI-104: the exact YAML last loaded or written -- the pack's own bytes
  // for a read-only pack pipeline.
  String? get baselineText => _baselineText;

  // REQ-UI-104 AC-004: re-runs the save-time checks against the current
  // document without writing it, so the fix helper can report whether a
  // schema error is really gone.
  Future<PipelineValidationResult> validateCurrentDocument() {
    final config = _pipelineConfig;
    if (config == null) {
      return Future.value(const PipelineValidationResult(
          valid: false, message: 'No pipeline is open.'));
    }
    return _service.validatePipeline(workspace, config, _yamlText);
  }

  // REQ-UI-102 AC-1: true for a first-party pack pipeline the server marked
  // `read_only` (see `PipelineReadResult.readOnly`). Every mutator below is
  // guarded through [_guardMutation] rather than checked individually, so a
  // future mutator cannot be added without also being guarded.
  bool _readOnly = false;
  String? _readOnlyReason;
  Map<String, String> _prefabTypes = const {};
  // REQ-UI-119: the project overlay's markers per node id, as the server read
  // them when the pipeline was opened. Display data only: it is kept beside
  // [_state], never inside it, so neither [toYaml] nor any save path can write
  // an overlay value into the pipeline file, and it is never edited or saved.
  Map<String, NodeOverlay> _nodeOverlays = const {};
  bool _loading = false;
  bool _dirty = false;
  // REQ-BUG-009: baselines the dirty flag is derived from, refreshed on
  // every successful load or write. [_baselineText] is the exact YAML last
  // loaded from, or last written to, the service — [initialize] sets
  // [_yamlText] to the server's raw bytes, whose formatting need not match
  // the serialiser's output. [_baselineCanonical] is
  // `serializePipelineYaml` of that same document — [toYaml], [fromYaml]
  // and [_syncYaml] all put the *canonical* serialisation into
  // [_yamlText], so comparing against the raw text alone would report an
  // edit on the very first Canvas/YAML toggle. See [_recomputeDirty].
  String? _baselineText;
  String? _baselineCanonical;
  String? _selectedNodeId;
  ReviewReport? _reviewReport;
  bool _reviewInFlight = false;
  // bug-004: coalescing state for [runReview]. [_reviewPending] marks a
  // request that arrived while a review was already in flight; the loop in
  // [_reviewUntilSettled] re-runs once per pending mark so no request is
  // silently dropped. [_reviewLoop] is the future of the currently running
  // loop (null when idle) — joiners await it instead of starting a second one.
  bool _reviewPending = false;
  Future<void>? _reviewLoop;
  String? _reviewError;

  // REQ-PIPELINE-071 AC-011/AC-012 (UI surface): the most recent implicit
  // trigger's (open or save) best-effort `stub_run_warning`, threaded
  // straight through from the read/write response so the editor can show it
  // without a second stub run. Cleared by [dismissStubRunWarning] and
  // overwritten by the next open or save.
  String? _stubRunWarning;
  // On-demand stub run state (AC-011: reachable from the UI on the same
  // terms as the CLI and CI). [_stubRunReport]/[_stubRunActionError] hold
  // the outcome of the last on-demand invocation; independent of the
  // implicit-trigger warning above.
  StubRunReport? _stubRunReport;
  bool _stubRunInFlight = false;
  String? _stubRunActionError;

  // FB-011 rename baseline (per source node). Tracks the "last known
  // non-empty" channel names per pattern key + the default channel so the
  // FB-011 rename cascade can survive empty-string intermediate states
  // emitted by `OutputsSection._composeOutputs` (which drops rows whose
  // name field is currently empty mid-edit). Without this baseline a user
  // who clears the field to retype loses the original channel name on the
  // first emit — the next non-empty emit has no `prior` to diff against
  // and the cascade silently fails. The baseline only updates when the
  // current value is non-empty, so empty intermediates are tolerated.
  final Map<String, ScriptOutputs> _renameBaselineByNodeId = {};

  // REQ-UI-048: command stacks. Each entry pairs the pre-mutation
  // [EditorPipelineState] with the post-mutation one. Undo pops from
  // [_undoStack] and pushes to [_redoStack]; redo is the inverse. Both
  // stacks are scoped to this controller instance, which gives the
  // per-document isolation AC-005 requires (each [PipelineEditorScreen]
  // owns one controller, so switching documents naturally preserves
  // each stack).
  final List<_UndoEntry> _undoStack = [];
  final List<_UndoEntry> _redoStack = [];
  static const int undoStackCap = 100;
  static const Duration undoCoalesceWindow = Duration(milliseconds: 300);
  String? _lastCoalesceKey;
  DateTime? _lastCoalesceTimestamp;

  EditorPipelineState? get state => _state;
  String get yamlText => _yamlText;
  String? get error => _error;
  Object? get lastErrorDetails => _lastErrorDetails;
  String? get parseError => _parseError;
  // REQ-UI-016 AC-003: non-null when the last drag-to-link gesture was
  // rejected because it would have created a cycle. Cleared by
  // [clearLinkError] or by a subsequent successful link creation.
  String? get linkError => _linkError;
  // REQ-UI-023 AC-004: non-null when the last save attempt was rejected
  // because at least one script node's [outputs] block violates the
  // REQ-PIPELINE-020 schema as visible from the rest of the pipeline (a
  // declared output is still referenced downstream, duplicate names exist,
  // or a reserved-word pattern is used in the wrong mode). Cleared by
  // [clearSaveValidationError] or by the next successful save.
  String? get saveValidationError => _saveValidationError;
  // REQ-UI-079 AC-001: the server's own refusal message for a
  // `pack_is_first_party` write, or null when no such refusal is pending.
  String? get firstPartyWriteRefusal => _firstPartyWriteRefusal;
  // REQ-UI-079 AC-002: where a copy of the current document would land —
  // `.artalized/pipelines/<file name>.yaml` — or null when there is no
  // pending first-party refusal to offer a copy for.
  String? get workspaceCopyTargetPath {
    if (!_readOnly && _firstPartyWriteRefusal == null) return null;
    final config = _pipelineConfig;
    if (config == null) return null;
    final afterColon = config.contains(':')
        ? config.substring(config.indexOf(':') + 1)
        : config;
    final basename = afterColon.contains('/')
        ? afterColon.substring(afterColon.lastIndexOf('/') + 1)
        : afterColon;
    return '.artalized/pipelines/$basename';
  }

  // REQ-UI-079: true only when a first-party refusal is pending, a document
  // is loaded, and [projectId] is known (the workspace-browse probe needs
  // it). The screen uses this to decide whether the copy action is offered
  // at all.
  bool get canCopyIntoWorkspace =>
      (_readOnly || _firstPartyWriteRefusal != null) &&
      _state != null &&
      projectId != null;

  // REQ-UI-102 AC-1: true for a first-party pack pipeline the server marked
  // read-only. The screen disables the whole editing surface and shows the
  // read-only banner while this holds.
  bool get readOnly => _readOnly;

  // REQ-UI-119: the overlay marker of the node with this YAML node id (its map
  // key, as the server names it -- not the internal uuid), or null when the
  // project's overlay did not change it.
  NodeOverlay? overlayFor(String yamlNodeId) => _nodeOverlays[yamlNodeId];
  String? get readOnlyReason => _readOnlyReason;

  // REQ-UI-102 AC-1: single guard used by every mutator below. Returns true
  // (meaning "blocked") when the document is read-only, so a keyboard
  // shortcut or programmatic call cannot bypass the state the banner
  // advertises.
  bool _guardMutation() => _readOnly;

  // REQ-UI-079 AC-004: true once [copyIntoWorkspace] has succeeded — the
  // screen uses this to disable Run, since [pipelineConfig] no longer names
  // the registered pack pipeline.
  bool get retargetedToWorkspaceCopy => _retargetedToWorkspaceCopy;

  bool get loading => _loading;
  bool get dirty => _dirty;
  // REQ-PIPELINE-013 AC-003' (UI surface): selected node id is owned by the
  // controller so reviewer triggers — wired in [setSelectedNode] — can fire
  // on focus loss without depending on a particular screen widget.
  String? get selectedNodeId => _selectedNodeId;
  ReviewReport? get reviewReport => _reviewReport;
  bool get reviewInFlight => _reviewInFlight;
  String? get reviewError => _reviewError;
  // REQ-PIPELINE-071 AC-011/AC-012 (UI surface): non-null when the most
  // recent open or save found a failing path, unreachable branch, or
  // non-derivable fan-out. Cleared by [dismissStubRunWarning].
  String? get stubRunWarning => _stubRunWarning;
  StubRunReport? get stubRunReport => _stubRunReport;
  bool get stubRunInFlight => _stubRunInFlight;
  String? get stubRunActionError => _stubRunActionError;
  List<EditorNode> get nodes => _state?.nodes ?? [];
  List<EditorEdge> get edges => _state?.edges ?? [];

  // REQ-UI-048 AC-001/AC-004: undo/redo availability for toolbar buttons
  // and keyboard shortcuts.
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  // REQ-UI-048 AC-005/AC-006: exposed for the unit tests that assert depth
  // cap, redo-stack invalidation, and coalescing.
  int get undoStackDepth => _undoStack.length;
  int get redoStackDepth => _redoStack.length;

  // REQ-UI-048: pushes one snapshot pair onto the undo stack. Every
  // YAML-mutating method captures its `before` snapshot, performs its
  // mutation against `_state`, and then calls this helper with the new
  // state. The redo stack is cleared on every recorded change because a
  // forward branch overrides the previously-undone history.
  //
  // Coalescing: when [coalesceKey] is non-null and equal to the last
  // recorded key, and the call lands within [undoCoalesceWindow] of the
  // last recorded timestamp, the most-recent entry is extended so its
  // `after` snapshot becomes the latest state. The entry's `before`
  // snapshot is preserved, which gives the user a single undo step back to
  // the pre-burst state.
  void _recordChange(
    EditorPipelineState before,
    EditorPipelineState after, {
    String? coalesceKey,
  }) {
    final now = _clock();
    final shouldCoalesce = coalesceKey != null &&
        coalesceKey == _lastCoalesceKey &&
        _lastCoalesceTimestamp != null &&
        now.difference(_lastCoalesceTimestamp!) < undoCoalesceWindow &&
        _undoStack.isNotEmpty;
    if (shouldCoalesce) {
      final last = _undoStack.removeLast();
      _undoStack.add(_UndoEntry(
        before: last.before,
        after: after,
        coalesceKey: coalesceKey,
      ));
    } else {
      _undoStack.add(_UndoEntry(
        before: before,
        after: after,
        coalesceKey: coalesceKey,
      ));
      while (_undoStack.length > undoStackCap) {
        _undoStack.removeAt(0);
      }
    }
    _lastCoalesceKey = coalesceKey;
    _lastCoalesceTimestamp = now;
    _redoStack.clear();
  }

  // REQ-UI-048 AC-001/AC-003/AC-004: revert the most recent recorded
  // change. Restores `_state` to the captured pre-mutation snapshot,
  // re-derives YAML, reseeds the FB-011/012 rename baseline against the
  // restored state, and clears any selection that no longer matches an
  // existing node. No-ops when the stack is empty so the toolbar button
  // disabled-state and the keyboard shortcut can both call through
  // unguarded.
  void undo() {
    if (_undoStack.isEmpty || _guardMutation()) return;
    final entry = _undoStack.removeLast();
    _redoStack.add(entry);
    _state = entry.before;
    _afterStackTransition();
  }

  // REQ-UI-048 AC-001/AC-003/AC-004: reapply the most recently undone
  // change. Inverse of [undo].
  void redo() {
    if (_redoStack.isEmpty || _guardMutation()) return;
    final entry = _redoStack.removeLast();
    _undoStack.add(entry);
    _state = entry.after;
    _afterStackTransition();
  }

  // Shared post-transition bookkeeping for [undo] and [redo].
  void _afterStackTransition() {
    // Break the coalescing burst: the next mutation after an undo/redo
    // must start a fresh entry rather than extend the one we just moved.
    _lastCoalesceKey = null;
    _lastCoalesceTimestamp = null;
    // The FB-011/012 rename baseline is keyed off node outputs; after
    // restoring an earlier snapshot, re-derive it so the next rename
    // cascade compares against the now-current state.
    _seedRenameBaseline();
    // If the selection no longer points to an existing node (e.g. the
    // restored state predates an add-node), clear it so the property
    // panel hides cleanly.
    if (_selectedNodeId != null &&
        _state != null &&
        !_state!.nodes.any((n) => n.id == _selectedNodeId)) {
      _selectedNodeId = null;
    }
    _syncYaml();
  }

  // REQ-UI-048 AC-005: empty both stacks. Called on document load
  // (`initialize`, successful `fromYaml`) — opening a new document
  // discards the prior document's history.
  void _clearUndoHistory() {
    _undoStack.clear();
    _redoStack.clear();
    _lastCoalesceKey = null;
    _lastCoalesceTimestamp = null;
  }

  static const _newPipelineTemplate = '''
pipeline:
  id: new-pipeline

  nodes:
    start:
      type: start
      run_lane: main
''';

  Future<void> initialize() async {
    // REQ-UI-048 AC-005: document load clears the undo stack.
    _clearUndoHistory();
    if (pipelineConfig == null) {
      final result = parsePipelineYaml(_newPipelineTemplate);
      _yamlText = _newPipelineTemplate;
      _state = result.isSuccess
          ? result.state
          : const EditorPipelineState(pipelineId: '', nodes: [], edges: []);
      _seedRenameBaseline();
      _setBaseline(_newPipelineTemplate, _state);
      _loading = false;
      notifyListeners();
      return;
    }

    _loading = true;
    _error = null;
    notifyListeners();

    var migrated = false;
    try {
      final readResult = await _service.readPipeline(workspace, pipelineConfig!);
      _yamlText = readResult.yaml;
      // REQ-PIPELINE-071 AC-011/AC-012: surface the open trigger's
      // best-effort stub-run warning as soon as it arrives.
      _stubRunWarning = readResult.stubRunWarning;
      // REQ-UI-102 AC-1: carry the server's read-only verdict through.
      _readOnly = readResult.readOnly;
      _readOnlyReason = readResult.readOnlyReason;
      // REQ-BUG-022: resolved prefab kinds from the server, kept so every
      // later re-parse of this document shows the same kinds.
      _prefabTypes = readResult.prefabTypes;
      _nodeOverlays = readResult.nodeOverlays;
      final result = parsePipelineYaml(_yamlText, prefabTypes: _prefabTypes);
      if (result.isSuccess) {
        _state = result.state;
        _parseError = null;
        _seedRenameBaseline();
        // REQ-BUG-009: baseline against the migrated in-memory state before
        // the auto-save attempt below, so that if the write is refused
        // (e.g. REQ-UI-079 first-party refusal) the editor still reads
        // clean rather than reporting a spurious edit for the migration.
        _setBaseline(_yamlText, result.state);
        migrated = result.migrated;
        // REQ-UI-102 AC-1: a read-only document's migration auto-save would
        // only be refused by the server -- skip it rather than round-trip a
        // guaranteed failure.
        if (migrated && !_readOnly) {
          // Auto-save migrated pipelines so subsequent loads skip migration.
          // `save()` already triggers a review of its own, so this branch
          // must not fire a second one below.
          await save();
        }
      } else {
        _parseError = result.error;
      }
    } catch (e) {
      _error = 'Could not load the pipeline.';
      _lastErrorDetails = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
    // REQ-UI-102 AC-2: an existing pipeline's findings load on open, without
    // waiting for a save the user has no reason to make -- the reviewer
    // reads the file on disk, which for a freshly opened pipeline is
    // exactly the current document. `save()` above already triggers a
    // review when the load migrated the document, so skip firing a second
    // one here.
    if ((!migrated || _readOnly) && _state != null) {
      unawaited(runReview());
    }
  }

  void addNode(EditorNode node) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    final index = _state!.nextNodeIndex + 1;
    final namedNode = node.name == null
        ? node.copyWith(name: () => defaultNodeName(node.type, index))
        : node;
    _state = _state!.copyWith(
      nodes: [..._state!.nodes, namedNode],
      nextNodeIndex: index,
    );
    _recordChange(before, _state!);
    _syncYaml();
  }

  // Generates a node id that never collides with an existing node, even after
  // a removal. The id is derived from the monotonic [nextNodeIndex] (never
  // decremented, unlike the node count) and then defensively advanced past any
  // id that already exists. Shared by every node-insertion path so id numbering
  // stays collision-free even when the author deletes a node between adds.
  String nextNodeId() {
    if (_state == null) return 'new_node_1';
    var candidate = _state!.nextNodeIndex + 1;
    while (_state!.nodes.any((n) => n.id == 'new_node_$candidate')) {
      candidate++;
    }
    return 'new_node_$candidate';
  }

  // Quick-add a downstream node connected to [sourceId] with a single inbound
  // edge, then auto-select it. Used by the canvas right-click / keyboard /
  // long-press quick-add affordances.
  //
  //  - The new node is a fresh, distinct edge target, so the source keeps every
  //    existing downstream edge (siblings, no splicing).
  //  - `agent_router` sources attach on their primary / first-declared branch (the
  //    channel of the first existing outbound edge, else the neutral `output`
  //    channel the author renames afterwards via the detail panel).
  //  - `fan_out` sources attach after their nearest downstream `merge` (sibling
  //    at the parent level); when no merge is reachable the edge falls back to
  //    the fan-out node itself.
  //
  // The node, edge and index bump are committed as one undo entry so a single
  // undo removes the whole quick-add.
  void addConnectedNode({required String sourceId, required DagNodeKind kind}) {
    if (_state == null || _guardMutation()) return;
    final source =
        _state!.nodes.where((n) => n.id == sourceId).firstOrNull;
    if (source == null) return;
    final before = _state!;

    final attachment = _resolveQuickAddAttachment(source);
    final attachSourceId = attachment.$1;
    final channel = attachment.$2;
    final attachSource =
        _state!.nodes.where((n) => n.id == attachSourceId).firstOrNull;

    final newId = nextNodeId();
    final index = _state!.nextNodeIndex + 1;
    final newNode = EditorNode(
      id: newId,
      type: kind,
      name: defaultNodeName(kind, index),
      input: '$attachSourceId.$channel',
    );

    // Project the edge exactly as addEdge would: drop the label for the
    // implicit `output` channel on a source without an outputs block, and flag
    // the source's declared default channel so it renders dashed.
    final outputChannel =
        attachSource?.outputs == null && channel == 'output' ? null : channel;
    final isDefault = attachSource?.outputs?.defaultName != null &&
        channel == attachSource!.outputs!.defaultName;
    final newEdge = EditorEdge(
      source: attachSourceId,
      target: newId,
      outputChannel: outputChannel,
      isDefault: isDefault,
    );

    _state = _state!.copyWith(
      nodes: [..._state!.nodes, newNode],
      edges: [..._state!.edges, newEdge],
      nextNodeIndex: index,
    );
    _recordChange(before, _state!);
    _syncYaml();
    // AC-002: auto-select so the property panel surfaces the new node's empty
    // config. setSelectedNode also fires the reviewer against the new state.
    setSelectedNode(newId);
  }

  // Resolves the (attach-source id, channel) a quick-added node should connect
  // to for [source]. See [addConnectedNode] for the branch-aware rules.
  (String, String) _resolveQuickAddAttachment(EditorNode source) {
    if (source.type == DagNodeKind.fanOut) {
      final merge = _nearestDownstreamMerge(source.id);
      final target = merge ?? source;
      return (target.id, _defaultChannelFor(target));
    }
    if (source.type == DagNodeKind.agentRouter) {
      return (source.id, _firstOutboundChannel(source.id) ?? 'output');
    }
    return (source.id, _defaultChannelFor(source));
  }

  // The channel a new edge from [node] consumes by default: the source's
  // declared default output when it has an outputs block, otherwise the
  // implicit `output` channel.
  static String _defaultChannelFor(EditorNode node) =>
      node.outputs?.defaultChannelName ?? 'output';

  // Channel of the first existing outbound edge from [sourceId], or null when
  // the node has no downstream edges yet. Used to attach a logic quick-add to
  // its first-declared branch.
  String? _firstOutboundChannel(String sourceId) {
    for (final edge in _state!.edges) {
      if (edge.source == sourceId) {
        return edge.outputChannel ?? 'output';
      }
    }
    return null;
  }

  // Breadth-first search downstream from [fanOutId] for the nearest `merge`
  // node, following the current edge set. Returns null when no merge is
  // reachable (e.g. an incomplete fan-out with no merge authored yet).
  EditorNode? _nearestDownstreamMerge(String fanOutId) {
    final adjacency = <String, List<String>>{};
    for (final edge in _state!.edges) {
      adjacency.putIfAbsent(edge.source, () => []).add(edge.target);
    }
    final visited = <String>{};
    final queue = <String>[...?adjacency[fanOutId]];
    while (queue.isNotEmpty) {
      final id = queue.removeAt(0);
      if (!visited.add(id)) continue;
      final node = _state!.nodes.where((n) => n.id == id).firstOrNull;
      if (node == null) continue;
      if (node.type == DagNodeKind.merge) return node;
      final next = adjacency[id];
      if (next != null) queue.addAll(next);
    }
    return null;
  }

  void removeNode(String nodeId) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    _state = _state!.copyWith(
      nodes: _state!.nodes.where((n) => n.id != nodeId).toList(),
      edges: _state!.edges
          .where((e) => e.source != nodeId && e.target != nodeId)
          .toList(),
    );
    _recordChange(before, _state!);
    _syncYaml();
  }

  void addEdge(EditorEdge edge) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    EditorNode? sourceNode;
    for (final node in _state!.nodes) {
      if (node.id == edge.source) {
        sourceNode = node;
        break;
      }
    }
    // REQ-UI-023 / feedback Bug #1: when the source declares an `outputs`
    // block, the new edge must consume a declared channel — not the
    // implicit `output` channel, which doesn't exist on that source and
    // would immediately raise the dangling-reference inline error in the
    // property panel. Pick the source's `default` when set, otherwise the
    // first declared output name; fall back to `output` only when the
    // source has no outputs declared.
    final channel = _resolveDragChannel(sourceNode, edge.outputChannel);
    final isDefault = sourceNode?.outputs?.defaultName != null &&
        channel == sourceNode!.outputs!.defaultName;
    final resolvedEdge = EditorEdge(
      source: edge.source,
      target: edge.target,
      outputChannel: sourceNode?.outputs == null && channel == 'output'
          ? null
          : channel,
      isDefault: isDefault,
    );
    final updatedNodes = _state!.nodes.map((n) {
      if (n.id == edge.target) {
        return n.copyWith(input: () => '${edge.source}.$channel');
      }
      return n;
    }).toList();
    // The pipeline YAML model carries one input per node, so the edges
    // projection must also have at most one edge per target. Any prior
    // edge to the same target is replaced — that keeps the in-memory
    // edges list consistent with the serialised YAML before the next
    // round-trip.
    final filteredEdges =
        _state!.edges.where((e) => e.target != edge.target).toList();
    _state = _state!.copyWith(
      nodes: updatedNodes,
      edges: [...filteredEdges, resolvedEdge],
    );
    _recordChange(before, _state!);
    _syncYaml();
  }

  // Decide which channel name a new drag-to-link edge should consume on
  // [sourceNode]. Honours an explicit [requested] channel when it matches a
  // declared output; otherwise defers to the source's
  // [ScriptOutputs.defaultChannelName] semantics; otherwise the implicit
  // `output` channel for sources without an outputs block.
  static String _resolveDragChannel(EditorNode? sourceNode, String? requested) {
    final outputs = sourceNode?.outputs;
    if (outputs == null) return 'output';
    if (requested != null && outputs.allChannelNames.contains(requested)) {
      return requested;
    }
    return outputs.defaultChannelName ?? 'output';
  }

  // REQ-UI-016 AC-001/AC-003: validates a drag-to-link request and, when
  // accepted, creates the edge and updates YAML. Returns a [LinkResult]
  // describing the outcome so the canvas can choose its visual response.
  //
  // Validation order matters: self-loop and duplicate take precedence over
  // cycle detection so a self-link or repeat drag never surfaces a noisy
  // error banner — both are intentional silent no-ops per the spec.
  LinkResult tryCreateEdge(String source, String target) {
    if (_state == null) return LinkResult.noState;
    if (_guardMutation()) return LinkResult.noState;

    final isSelfLoop = source == target;
    if (isSelfLoop) {
      _setLinkError(linkCycleErrorMessage);
      return LinkResult.cycle;
    }

    // Start nodes are pipeline entry points and never accept incoming edges
    // (REQ-UI-029 AC-002). This is a silent no-op — no error banner needed.
    final targetNode = _state!.nodes.where((n) => n.id == target).firstOrNull;
    if (targetNode?.type == DagNodeKind.start) {
      return LinkResult.invalidTarget;
    }

    final isDuplicate = _state!.edges
        .any((e) => e.source == source && e.target == target);
    if (isDuplicate) {
      // AC-003 first sentence: silent no-op. Do not touch [_linkError]; if
      // a previous gesture left an error visible, the user dismisses it
      // explicitly via [clearLinkError].
      return LinkResult.duplicate;
    }

    if (_introducesCycle(source, target)) {
      _setLinkError(linkCycleErrorMessage);
      return LinkResult.cycle;
    }

    addEdge(EditorEdge(source: source, target: target));
    if (_linkError != null) {
      _linkError = null;
      notifyListeners();
    }
    return LinkResult.created;
  }

  // True iff a directed path exists from [target] back to [source] in the
  // current edge set; adding an edge (source → target) would close that path
  // into a cycle.
  bool _introducesCycle(String source, String target) {
    final adjacency = <String, List<String>>{};
    for (final e in _state!.edges) {
      adjacency.putIfAbsent(e.source, () => []).add(e.target);
    }
    final visited = <String>{};
    final stack = <String>[target];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current == source) return true;
      if (!visited.add(current)) continue;
      final neighbours = adjacency[current];
      if (neighbours != null) stack.addAll(neighbours);
    }
    return false;
  }

  void _setLinkError(String message) {
    if (_linkError == message) return;
    _linkError = message;
    notifyListeners();
  }

  // Dismisses the cycle banner. Called when the user taps the banner or
  // when a subsequent valid link succeeds.
  void clearLinkError() {
    if (_linkError == null) return;
    _linkError = null;
    notifyListeners();
  }

  // REQ-UI-023 AC-004: dismisses the save-validation banner. Called when the
  // user taps the banner or when a subsequent valid save succeeds.
  void clearSaveValidationError() {
    if (_saveValidationError == null) return;
    _saveValidationError = null;
    notifyListeners();
  }

  // bug-011: dismisses a save/load error banner. [error] is set both by a
  // failed [initialize] (no [state] to recover into — the screen shows a
  // dead-end message, which is correct there) and by a failed [save] (the
  // in-memory [state] is still perfectly valid and editable). The screen
  // uses this to let the user dismiss a save-time error and keep working —
  // without it, a rejected save had no way back to the canvas short of an
  // app restart.
  void clearError() {
    if (_error == null) return;
    _error = null;
    _lastErrorDetails = null;
    notifyListeners();
  }

  // REQ-PIPELINE-071 AC-011/AC-012: dismisses the implicit-trigger stub-run
  // warning banner. Called when the user taps the banner; overwritten
  // (dismissed or not) by the next open or save.
  void dismissStubRunWarning() {
    if (_stubRunWarning == null) return;
    _stubRunWarning = null;
    notifyListeners();
  }

  // REQ-PIPELINE-071 AC-011 (UI surface): on-demand stub run, invoked from
  // the editor's toolbar action on the same terms as the CLI's `stub-run`
  // subcommand and the CI enumeration gate. Unlike [runReview], concurrent
  // taps are not coalesced -- the action is user-initiated and rare enough
  // that a simple in-flight guard (ignore a second tap while one is running)
  // is sufficient; there is no background trigger that could race it.
  Future<void> runStubRun() async {
    if (pipelineConfig == null || _stubRunInFlight) return;
    _stubRunInFlight = true;
    _stubRunActionError = null;
    notifyListeners();
    try {
      _stubRunReport =
          await _service.stubRunPipeline(workspace, pipelineConfig!);
    } catch (e) {
      _stubRunActionError = e.toString();
    }
    if (_disposed) return;
    _stubRunInFlight = false;
    notifyListeners();
  }

  // Dismisses the on-demand stub run's last result/error so a subsequent
  // invocation starts from a clean slate. Called after the caller has
  // presented the outcome (e.g. closed the result dialog).
  void clearStubRunAction() {
    if (_stubRunReport == null && _stubRunActionError == null) return;
    _stubRunReport = null;
    _stubRunActionError = null;
    notifyListeners();
  }

  // REQ-UI-079 AC-005: dismisses the first-party copy offer without writing
  // anything. Neither [_state] nor [_dirty] is touched — the pack pipeline
  // and the editor are left exactly as they were before the refused save.
  void dismissFirstPartyWriteRefusal() {
    if (_firstPartyWriteRefusal == null) return;
    _firstPartyWriteRefusal = null;
    notifyListeners();
  }

  // REQ-UI-079 AC-002/AC-004: probes whether [workspaceCopyTargetPath]
  // already names an existing file, so the caller can decide whether to
  // prompt for an overwrite before calling [copyIntoWorkspace]. Any failure
  // (including the server's "path is not a directory" error when
  // `.artalized/pipelines` does not exist yet) is treated as "the target is
  // not there" — the same answer the pre-existing unconditional-write
  // behaviour gives, so no regression is introduced by treating an
  // unrelated browse failure the same way.
  //
  // REQ-UI-107: also reports every binding file the copy would overwrite, so
  // one combined confirmation covers the pipeline and its bindings. A failed
  // binding probe counts as "no binding targets".
  Future<List<String>> existingWorkspaceCopyTargets() async {
    final target = workspaceCopyTargetPath;
    final id = projectId;
    if (target == null || id == null) return const <String>[];
    final existing = <String>[];
    final basename = target.substring(target.lastIndexOf('/') + 1);
    try {
      final result = await _service.browseWorkspace(id, '.artalized/pipelines');
      if (result.entries.any((e) => e.kind == 'file' && e.name == basename)) {
        existing.add(target);
      }
    } catch (_) {
      // Treated as "the pipeline target is not there".
    }
    try {
      final source = _pipelineConfig;
      if (source == null) return existing;
      final bindings = await _service.bindingCopyTargets(workspace, source);
      existing.addAll(bindings.where((t) => t.exists).map((t) => t.path));
    } catch (_) {
      // Treated as "no binding targets".
    }
    return existing;
  }

  // REQ-UI-079 AC-002/AC-004: writes the editor's currently loaded content
  // to [workspaceCopyTargetPath] and, on success, retargets the active
  // document to the new workspace-owned copy. No-ops when
  // [canCopyIntoWorkspace] is false.
  //
  // REQ-UI-104: [content] overrides what is written. The fix helper passes the
  // pack's [baselineText] so the copy is byte-identical to the pack; the
  // editor then shows that content, while the user's unsaved edits travel to
  // the helper as its document. Defaults to today's serialised state.
  Future<void> copyIntoWorkspace({String? content}) async {
    if (!canCopyIntoWorkspace) return;
    final target = workspaceCopyTargetPath!;
    final yaml = content ?? serializePipelineYaml(_state!);
    final sourcePipelineConfig = _pipelineConfig ?? '';
    try {
      // REQ-UI-107: bindings land first so the copy, auto-registered by the
      // write below, is runnable as soon as it exists.
      await _service.copyBindings(workspace, sourcePipelineConfig);
      await _service.writePipeline(workspace, target, yaml);
      _pipelineConfig = target;
      if (content != null) {
        final parsed = parsePipelineYaml(content, prefabTypes: _prefabTypes);
        if (parsed.isSuccess) {
          _state = parsed.state;
          _parseError = null;
          _seedRenameBaseline();
          _clearUndoHistory();
        }
      }
      _yamlText = yaml;
      _setBaseline(yaml, _state);
      _recomputeDirty();
      _firstPartyWriteRefusal = null;
      // REQ-UI-102 AC-1 (spec OQ-2): the copy immediately becomes the
      // editable document in place -- no confirmation step, no reload.
      _readOnly = false;
      _readOnlyReason = null;
      // REQ-UI-119: the workspace copy belongs to no pack, so it takes no overlay.
      _nodeOverlays = const {};
      _retargetedToWorkspaceCopy = true;
      notifyListeners();
      // REQ-PIPELINE-013 AC-003' (UI surface): matches save() — findings
      // refresh against the newly written file.
      unawaited(runReview());
    } catch (e) {
      // Leave [_firstPartyWriteRefusal] set so the offer can be retried.
      _error = 'Could not save the pipeline.';
      _lastErrorDetails = e;
      notifyListeners();
    }
  }

  // REQ-UI-023 AC-004: channel names downstream nodes consume from
  // [sourceNodeId]. Each downstream `input: <source>.<channel>` contributes
  // its channel string; channels are the values the source node's outputs
  // block must continue to declare (otherwise the engine's Fail Fast
  // registration check would reject the pipeline). Returns an empty set
  // when the controller has no loaded state or no downstream consumer
  // references this source.
  Set<String> referencedChannelsFor(String sourceNodeId) {
    final state = _state;
    if (state == null) return const <String>{};
    final channels = <String>{};
    for (final node in state.nodes) {
      final input = node.input;
      if (input == null) continue;
      final parts = input.split('.');
      if (parts.length < 2) continue;
      if (parts.first != sourceNodeId) continue;
      channels.add(parts.skip(1).join('.'));
    }
    return channels;
  }

  // REQ-PIPELINE-078 AC-006 / REQ-PIPELINE-079 AC-007: every `agent` node
  // transitively upstream of [nodeId] via the editor's own
  // `input: <source>.<channel>` chain (the canonical uuid form) -- the
  // base-session dropdown's contents. Excludes the node itself and stops at
  // nodes the graph does not reach; a cycle in hand-edited YAML cannot loop
  // forever because each uuid is visited once. Deliberately narrower than the
  // engine's own rule (which also accepts a contract-bound `agent_router` node): the
  // editor only offers the construct an author is most likely to mean. Named
  // for the filter on the *candidates* (agent nodes only -- only an agent
  // records a resumable session), not for the caller: a `pipeline` node calls
  // this too, since a nested-run's base session is handed down from the same
  // kind of upstream agent node.
  List<EditorNode> validBaseSessionNodesFor(String nodeId) {
    final state = _state;
    if (state == null) return const <EditorNode>[];
    final byId = {for (final node in state.nodes) node.id: node};
    final ancestorIds = <String>{};
    final stack = <String>[];
    final direct = byId[nodeId]?.input;
    if (direct != null) {
      final sourceId = direct.split('.').first;
      stack.add(sourceId);
    }
    while (stack.isNotEmpty) {
      final candidate = stack.removeLast();
      if (!ancestorIds.add(candidate)) continue;
      final candidateInput = byId[candidate]?.input;
      if (candidateInput == null) continue;
      stack.add(candidateInput.split('.').first);
    }
    return [
      for (final id in ancestorIds)
        if (byId[id] != null && byId[id]!.type == DagNodeKind.agent) byId[id]!,
    ];
  }

  // REQ-PIPELINE-078 AC-007 (editor half): block the save when a declared
  // `base_session` is not one of [validBaseSessionNodesFor]'s valid upstream
  // agent nodes -- naming both the declaring node and the invalid base,
  // matching the engine's own startup rejection message shape. This does not
  // replace the server's own rejection (Task 03) -- both halves of AC-007
  // must independently hold.
  //
  // REQ-PIPELINE-079 AC-007: a `pipeline` node's `base_session` is checked by
  // the same rule -- it names an upstream node in the *caller* pipeline, the
  // same graph this method already walks. An `inputs.<name>` form (the
  // callee-side reference to its own declared `session` input) names an
  // input, not a node, and is not this method's concern -- it is skipped
  // here, not rejected; the server validates the input/session pairing.
  String? _validateBaseSessionForSave() {
    final state = _state;
    if (state == null) return null;
    for (final node in state.nodes) {
      final baseSession = node.baseSession;
      if (baseSession == null || baseSession == 'predecessor') continue;
      if (baseSession.startsWith('inputs.')) continue;
      final validBases = validBaseSessionNodesFor(node.id);
      final isValid = validBases.any((n) => n.mapKey == baseSession);
      if (!isValid) {
        return "node '${node.displayName}': base_session '$baseSession' is "
            "not a valid upstream agent node of '${node.displayName}'";
      }
    }
    return null;
  }

  // REQ-UI-023 AC-004: re-derives the cross-node outputs invariants every
  // save() must satisfy and returns the first violation as a human-readable
  // string (or null when valid). Delegates the per-node rules to
  // [ScriptOutputsValidator.validateForSave] so the panel section
  // ([OutputsSection]) and the save-block share the same rule definitions —
  // adding a new rule only touches the validator.
  String? _validateOutputsForSave() {
    final state = _state;
    if (state == null) return null;
    for (final node in state.nodes) {
      final outputs = node.outputs;
      if (outputs == null) continue;
      final error = ScriptOutputsValidator.validateForSave(
        outputs: outputs,
        referencedOutputs: referencedChannelsFor(node.id),
        nodeDisplayName: node.displayName,
      );
      if (error != null) return error;
    }
    return null;
  }

  void removeEdge(String source, String target) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    final updatedNodes = _state!.nodes.map((n) {
      if (n.id == target && n.input != null && n.input!.startsWith(source)) {
        return n.copyWith(input: () => null);
      }
      return n;
    }).toList();
    _state = _state!.copyWith(
      nodes: updatedNodes,
      edges: _state!.edges
          .where((e) => !(e.source == source && e.target == target))
          .toList(),
    );
    _recordChange(before, _state!);
    _syncYaml();
  }

  void updateNodeProperties(
    String nodeId,
    EditorNode updated, {
    String? coalesceKey,
  }) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    // FB-011 + FB-012: when the user renames an output name (or the default
    // channel) on a script-node, cascade the rename through every
    // downstream `input` ref so the canvas edges + saved YAML stay
    // consistent. The cascade compares the updated outputs against the
    // rename BASELINE — a per-node snapshot that only updates on
    // non-empty current values — rather than against the immediate prior
    // state. This is the FB-012 fix: `OutputsSection._composeOutputs`
    // drops rows whose name field is currently empty, so a user who
    // clears the field to retype loses the prior channel name on the
    // first emit; the baseline preserves it across the empty intermediate.
    final baseline = _renameBaselineByNodeId[nodeId];
    final renames = _detectOutputRenames(baseline, updated.outputs);
    final updatedNodes = _state!.nodes.map((n) {
      if (n.id == nodeId) return updated;
      // Cascade only when this node's input references the renamed source
      // via one of the old channel names. Other nodes are untouched.
      if (renames.isEmpty || n.input == null) return n;
      final input = n.input!;
      final dotIndex = input.indexOf('.');
      if (dotIndex < 0) return n;
      final sourceSegment = input.substring(0, dotIndex);
      if (sourceSegment != nodeId) return n;
      final channel = input.substring(dotIndex + 1);
      final renamedTo = renames[channel];
      if (renamedTo == null) return n;
      return n.copyWith(input: () => '$nodeId.$renamedTo');
    }).toList();
    // Recompute affected edges from the (possibly cascaded) downstream
    // input refs. Always deriving from `target.input` rather than mutating
    // `edge.outputChannel` in place gives a single source of truth and
    // keeps two distinct behaviours coherent:
    //  - FB-011: when the cascade rewrites `target.input` from
    //    `<src>.<old>` to `<src>.<new>`, the edge's `outputChannel`
    //    naturally follows.
    //  - FB-014: when the source no longer declares the channel referenced
    //    by `target.input` (user cleared the row mid-edit, or removed it
    //    entirely), the edge's `outputChannel` becomes null so the canvas
    //    stops painting the stale label. The downstream `input` ref is
    //    intentionally not rewritten — the FB-012 baseline preserves the
    //    prior channel so retyping re-establishes the cascade, and the
    //    AC-004 save-block still surfaces the dangling reference.
    final updatedOutputs = updated.outputs;
    final declaredChannels =
        updatedOutputs?.allChannelNames ?? const <String>{};
    final targetById = {for (final n in updatedNodes) n.id: n};
    final updatedEdges = _state!.edges.map((e) {
      if (e.source != nodeId) return e;
      final target = targetById[e.target];
      final input = target?.input;
      if (input == null) return e;
      final dotIndex = input.indexOf('.');
      if (dotIndex < 0) return e;
      final inputSource = input.substring(0, dotIndex);
      if (inputSource != nodeId) return e;
      final channel = input.substring(dotIndex + 1);
      // FB-014: only paint a label for channels the source CURRENTLY
      // declares. Sources without an outputs block keep the legacy
      // implicit `output` (no label) behaviour.
      final stillDeclared =
          updatedOutputs != null && declaredChannels.contains(channel);
      final isDefault = stillDeclared &&
          updatedOutputs.defaultName != null &&
          channel == updatedOutputs.defaultName;
      return EditorEdge(
        source: e.source,
        target: e.target,
        outputChannel: stillDeclared ? channel : null,
        isDefault: isDefault,
      );
    }).toList();
    _state = _state!.copyWith(nodes: updatedNodes, edges: updatedEdges);
    _updateRenameBaseline(nodeId, baseline, updated.outputs);
    _recordChange(before, _state!, coalesceKey: coalesceKey);
    _syncYaml();
  }

  // Seeds the FB-011/012 rename baseline from the current `_state.nodes`.
  // Called whenever the state is replaced wholesale (initial parse, YAML
  // toggle, etc.). Nodes without outputs are skipped — the baseline is
  // only meaningful for script-class nodes with declared channels.
  void _seedRenameBaseline() {
    _renameBaselineByNodeId.clear();
    final state = _state;
    if (state == null) return;
    for (final node in state.nodes) {
      final outputs = node.outputs;
      if (outputs == null) continue;
      _renameBaselineByNodeId[node.id] = outputs;
    }
  }

  // REQ-BUG-009: refreshes both dirty baselines from a document just
  // loaded from, or written to, the service. [state] is null when the
  // document has no parsed graph (a load or parse failure), which
  // [_recomputeDirty] reads as clean — matching today's "a failed load is
  // not dirty" behaviour.
  void _setBaseline(String text, EditorPipelineState? state) {
    _baselineText = text;
    _baselineCanonical = state == null ? null : serializePipelineYaml(state);
  }

  // REQ-BUG-009: derives [_dirty] from [_yamlText] against both baselines.
  // A cached field rather than a getter that re-serialises on every read —
  // [dirty] is read from `build()` on every frame (PopScope.canPop and the
  // save icon in pipeline_editor_screen.dart), so recomputing only at the
  // mutation sites keeps this to one string compare per edit instead of an
  // O(pipeline) serialisation in the paint path.
  void _recomputeDirty() {
    _dirty = _baselineText != null &&
        _yamlText != _baselineText &&
        _yamlText != _baselineCanonical;
  }

  // Updates the FB-012 rename baseline after a controller mutation.
  // For each pattern key in `updated.map` whose value is non-empty, the
  // baseline records that value. For empty values, the baseline keeps the
  // previously-known non-empty value (i.e. across an empty intermediate
  // the baseline does not regress). Default-channel updates follow the
  // same rule. Outputs going from non-null to null clears the baseline
  // entry; outputs going from null to non-null seeds it.
  void _updateRenameBaseline(
    String nodeId,
    ScriptOutputs? priorBaseline,
    ScriptOutputs? updated,
  ) {
    if (updated == null) {
      _renameBaselineByNodeId.remove(nodeId);
      return;
    }
    final priorMap = priorBaseline?.map ?? const <String, String>{};
    final priorDefault = priorBaseline?.defaultName;
    final nextMap = <String, String>{};
    // Preserve non-empty values from the prior baseline that the new
    // outputs no longer carry (e.g. the row's name field was momentarily
    // emptied and the row dropped out of updated.map).
    for (final entry in priorMap.entries) {
      if (entry.value.isNotEmpty) nextMap[entry.key] = entry.value;
    }
    for (final entry in updated.map.entries) {
      if (entry.value.isNotEmpty) {
        nextMap[entry.key] = entry.value;
      }
    }
    final nextDefault =
        (updated.defaultName != null && updated.defaultName!.isNotEmpty)
            ? updated.defaultName
            : priorDefault;
    _renameBaselineByNodeId[nodeId] = ScriptOutputs(
      mode: updated.mode,
      map: nextMap,
      defaultName: nextDefault,
      expression: updated.expression,
      typedFields: updated.typedFields,
    );
  }

  // Returns a map of old-channel-name → new-channel-name for outputs that
  // were renamed between [baseline] (the FB-012 last-stable snapshot) and
  // [updated]. Looks at both `outputs.map` (per-pattern channel names) and
  // `outputs.defaultName`. A "rename" is a same-pattern-key value change
  // (e.g. `{0: validated}` → `{0: success}`) or a default-channel value
  // change. Empty-string current values are treated as "user is mid-edit,
  // defer" — no rename is recorded — so the FB-011 cascade survives an
  // empty intermediate state. Net additions and removals are NOT cascaded;
  // those flow through the existing AC-004 dangling-reference / save-block.
  static Map<String, String> _detectOutputRenames(
    ScriptOutputs? baseline,
    ScriptOutputs? updated,
  ) {
    final renames = <String, String>{};
    if (baseline == null || updated == null) return renames;
    for (final entry in baseline.map.entries) {
      final newValue = updated.map[entry.key];
      if (newValue != null &&
          newValue.isNotEmpty &&
          newValue != entry.value) {
        renames[entry.value] = newValue;
      }
    }
    final priorDefault = baseline.defaultName;
    final updatedDefault = updated.defaultName;
    if (priorDefault != null &&
        updatedDefault != null &&
        updatedDefault.isNotEmpty &&
        priorDefault != updatedDefault) {
      renames[priorDefault] = updatedDefault;
    }
    return renames;
  }

  // REQ-UI-018 AC-002/AC-003: pins [nodeId] at canvas position [position].
  // The position is stored in the pipeline state's `layout` block keyed by
  // node UUID. Subsequent auto-layout runs skip pinned nodes so they stay
  // at their hand-tuned position. The block is serialised to YAML on the
  // next save() so the layout survives a session close and reopen (AC-003).
  void pinNodePosition(String nodeId, Offset position) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    final current = Map<String, dynamic>.from(_state!.layout ?? {});
    current[nodeId] = {'x': position.dx, 'y': position.dy};
    _state = _state!.copyWith(layout: () => current);
    _recordChange(before, _state!);
    _syncYaml();
  }

  // REQ-UI-018 AC-004: clears all pinned positions and re-runs auto-layout
  // for every node. The `layout` block is removed entirely so subsequent
  // saves write no `layout:` section, keeping the YAML minimal.
  void resetLayout() {
    if (_state == null || _guardMutation()) return;
    if (_state!.layout == null || _state!.layout!.isEmpty) return;
    final before = _state!;
    _state = _state!.copyWith(layout: () => null);
    _recordChange(before, _state!);
    _syncYaml();
  }

  // REQ-PIPELINE-015 AC-006: toggle the pipeline-level auto_start field.
  // The new value is persisted on the next save() — the toggle does NOT
  // immediately trigger or stop a running pipeline.
  void setAutoStart(bool value) {
    if (_state == null || _guardMutation() || _state!.autoStart == value) {
      return;
    }
    final before = _state!;
    _state = _state!.copyWith(autoStart: value);
    _recordChange(before, _state!);
    _syncYaml();
  }

  // Updates only the [name] field of the node identified by [id].
  // Edge references (which use the node id via YAML map key) are unaffected.
  void updateNodeName(String id, String newName, {String? coalesceKey}) {
    if (_state == null || _guardMutation()) return;
    final before = _state!;
    _state = _state!.copyWith(
      nodes: _state!.nodes.map((n) {
        if (n.id != id) return n;
        final trimmed = newName.trim();
        // Empty name clears the custom label; the node falls back to displaying its id.
        final resolvedName = trimmed.isEmpty ? null : trimmed;
        // REQ-UI-077 bug-001: renaming to the value already displayed is a
        // no-op and must leave a loader-synthesised name synthesised.
        return n.copyWith(
          name: () => resolvedName,
          nameIsSynthesized:
              resolvedName == n.name ? n.nameIsSynthesized : false,
        );
      }).toList(),
    );
    _recordChange(before, _state!, coalesceKey: coalesceKey);
    _syncYaml();
  }

  // Serialise current graph state to YAML text (for canvas -> YAML toggle).
  String toYaml() {
    if (_state == null) return _yamlText;
    final result = serializePipelineYaml(_state!);
    _yamlText = result;
    _recomputeDirty();
    notifyListeners();
    return result;
  }

  // Parse YAML text into graph state (for YAML -> canvas toggle).
  // Returns null on success, error string on failure.
  String? fromYaml(String yaml) {
    final result = parsePipelineYaml(yaml, prefabTypes: _prefabTypes);
    if (result.isSuccess) {
      _state = result.state;
      _yamlText = yaml;
      _parseError = null;
      _recomputeDirty();
      // The user just re-loaded the graph from YAML text — the prior
      // rename baseline (tracked against the previous canvas state) is
      // stale. Reseed from the freshly-parsed outputs.
      _seedRenameBaseline();
      // REQ-UI-048 AC-005: document load clears the undo stack. A YAML
      // re-parse is treated as a load: the prior canvas-edit history no
      // longer maps cleanly onto the freshly-parsed state.
      _clearUndoHistory();
      notifyListeners();
      return null;
    }
    _parseError = result.error;
    notifyListeners();
    return result.error;
  }

  void updateYamlText(String yaml) {
    if (_guardMutation()) return;
    _yamlText = yaml;
    _recomputeDirty();
    notifyListeners();
  }

  Future<void> save() async {
    // bug-013: with no parsed graph there is nothing to serialize, and
    // re-writing the raw (still-invalid) YAML text only re-triggers the
    // server rejection — wedging the editor on the non-dismissible error
    // screen (bug-011). The recovery path for a parse failure is the YAML
    // view + Canvas toggle (fromYaml re-parses), never save(). The Save
    // button is also disabled in this state, so this guard is defense in
    // depth against the keyboard shortcut and programmatic callers.
    if (_state == null || _guardMutation()) return;
    if (pipelineConfig == null) return;
    // bug-014: clear BOTH error slates at the top so each attempt starts
    // clean and only the current failure mode is shown — otherwise a stale
    // _saveValidationError banner survives a later early-return failure and
    // stacks a misleading second banner (surfaced by bug-011's rendering).
    _error = null;
    _saveValidationError = null;
    _firstPartyWriteRefusal = null;
    final ids = _state!.nodes.map((n) => n.id).toList();
    if (ids.length != ids.toSet().length) {
      _error = 'Duplicate uuid values within pipeline are not allowed';
      notifyListeners();
      return;
    }
    final names = _state!.nodes
        .map((n) => n.name)
        .where((n) => n != null)
        .cast<String>()
        .toList();
    if (names.length != names.toSet().length) {
      _error = 'Duplicate name values within pipeline are not allowed';
      notifyListeners();
      return;
    }
    // REQ-UI-023 AC-004: block the save when the cross-node outputs
    // invariants are violated. The inline section error already surfaced
    // the same condition during edit; the gate here matches the engine's
    // Fail Fast registration check so an invalid pipeline never reaches
    // disk.
    final outputsError = _validateOutputsForSave();
    if (outputsError != null) {
      _saveValidationError = outputsError;
      notifyListeners();
      return;
    }
    final baseSessionError = _validateBaseSessionForSave();
    if (baseSessionError != null) {
      _saveValidationError = baseSessionError;
      notifyListeners();
      return;
    }
    try {
      final yaml = serializePipelineYaml(_state!);
      // REQ-PIPELINE-071 AC-011/AC-012: surface the save trigger's
      // best-effort stub-run warning as soon as it arrives.
      _stubRunWarning =
          await _service.writePipeline(workspace, pipelineConfig!, yaml);
      _yamlText = yaml;
      _setBaseline(yaml, _state);
      _recomputeDirty();
      _saveValidationError = null;
      notifyListeners();
      // REQ-PIPELINE-013 AC-003' (UI surface): the save action is the implicit
      // "run review" trigger. Findings refresh against the just-written file.
      // Fire-and-forget — save itself must not block on the reviewer.
      unawaited(runReview());
    } catch (e) {
      // REQ-UI-079 AC-001: a pack_is_first_party refusal takes the place of
      // _error rather than accompanying it, so the screen renders exactly
      // one banner (the actionable copy offer) instead of stacking a
      // generic save-error banner on top of it (bug-014's exact class of
      // mistake, fixed once already for the other error slates above).
      if (e is PipelineEditorApiException &&
          e.code == packIsFirstPartyWriteErrorCode) {
        _firstPartyWriteRefusal = e.message;
      } else {
        _error = 'Could not save the pipeline.';
        _lastErrorDetails = e;
      }
      notifyListeners();
    }
  }

  // REQ-PIPELINE-013 AC-003' (UI surface): update the selected node. When the
  // selection changes (focus moves to a different node OR is cleared), fire
  // the reviewer so findings track the user's current focus point.
  // Selecting the same node again is a no-op — no review is triggered.
  void setSelectedNode(String? nodeId) {
    if (_selectedNodeId == nodeId) return;
    _selectedNodeId = nodeId;
    notifyListeners();
    unawaited(runReview());
  }

  // REQ-PIPELINE-013 AC-007: invoke the reviewer and store the canonical
  // report so the findings panel and inline node badges can render against
  // the most recent state. Concurrent calls coalesce WITHOUT dropping
  // (bug-004): a request that arrives while a review is in flight marks a
  // pending re-run executed once the in-flight one completes, so a
  // save-triggered review is never lost behind a selection-triggered one
  // (which left a stale report on screen for the just-written file). The
  // returned future completes when the report has converged on the latest
  // requested state.
  Future<void> runReview() {
    if (pipelineConfig == null) return Future<void>.value();
    final inFlight = _reviewLoop;
    if (inFlight != null) {
      _reviewPending = true;
      return inFlight;
    }
    // Publish the loop future BEFORE starting the loop: its synchronous
    // prefix calls notifyListeners(), and a reentrant runReview() from a
    // synchronous listener must coalesce instead of starting a second loop.
    final settled = Completer<void>();
    _reviewLoop = settled.future;
    unawaited(_reviewUntilSettled().whenComplete(() {
      _reviewLoop = null;
      settled.complete();
    }));
    return settled.future;
  }

  // bug-003: lets callers (e.g. the editor's Run action after a save) wait
  // for the in-flight review — including any coalesced pending re-run — to
  // converge without triggering a new one. Already-settled when idle.
  Future<void> get reviewSettled => _reviewLoop ?? Future<void>.value();

  Future<void> _reviewUntilSettled() async {
    _reviewInFlight = true;
    do {
      _reviewPending = false;
      _reviewError = null;
      if (_disposed) return;
      notifyListeners();
      try {
        final report =
            await _service.reviewPipeline(workspace, pipelineConfig!);
        _reviewReport = report;
      } catch (e) {
        _reviewError = e.toString();
      }
    } while (_reviewPending);
    _reviewInFlight = false;
    if (_disposed) return;
    notifyListeners();
  }

  void _syncYaml() {
    if (_state != null) {
      _yamlText = serializePipelineYaml(_state!);
    }
    _recomputeDirty();
    notifyListeners();
  }
}
