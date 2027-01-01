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

import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'dag_snapshot.dart';

// Returns the default display name for a new node of [type] at position [index].
// Index is the global 1-based counter of nodes added to the pipeline.
String defaultNodeName(DagNodeKind type, int index) {
  final label = switch (type) {
    DagNodeKind.start => 'Start',
    DagNodeKind.watch => 'Watch',
    DagNodeKind.agent => 'Agent',
    DagNodeKind.script => 'Script',
    DagNodeKind.agentRouter => 'Agent router',
    DagNodeKind.hitl => 'HITL',
    DagNodeKind.fanOut => 'Fan-out',
    DagNodeKind.merge => 'Merge',
    DagNodeKind.pipeline => 'Pipeline',
    DagNodeKind.review => 'Review',
  };
  return '$label #$index';
}

/// Where an agent node's instructions come from (REQ-UI-139 AC-001).
enum AgentPromptSource { contract, promptText, promptFile }

/// The node type the platform removed in favour of an agent node with a
/// `prompt_file:` (artalized REQ-PIPELINE-074). The editor cannot author it,
/// but a file that still declares it opens and saves without losing content.
const String removedScriptWithContextType = 'script_with_context';

// Generates a random UUID v4 string for new pipeline nodes.
String generateNodeUuid() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}

// REQ-PIPELINE-020 outputs block (REQ-UI-023 AC-001).
//
// Captures the user-authored routing config on a script
// node: [mode] is the routing strategy (`return_code` | `stdout` |
// `output_file`), [map] is the ordered pattern→output-name map, and
// [defaultName] is the optional fallback channel.
//
// The editor panel offers `return_code` and `stdout` in the picker per
// AC-001; `output_file` mode is preserved through round-trip but is not
// authored from the UI. [expression] is the JSONPath used by `output_file`
// mode and is carried opaquely so YAML round-trips faithfully.
@immutable
class ScriptOutputs {
  const ScriptOutputs({
    required this.mode,
    required this.map,
    this.defaultName,
    this.expression,
    this.typedFields = const <String, dynamic>{},
  });

  final String mode;
  final Map<String, String> map;
  final String? defaultName;
  final String? expression;
  // REQ-PIPELINE-126: a routing block may also declare typed output fields
  // (`count: {type: number}`) beside `mode`/`map`. The editor does not model
  // them, so they are preserved verbatim across parse and serialize.
  final Map<String, dynamic> typedFields;

  // Reserved output-name tokens defined in REQ-PIPELINE-020 AC-001/AC-006.
  // The engine maps `success` → exit code 0 and `failure` → any non-zero
  // exit; both are only valid in `return_code` mode.
  static const Set<String> reservedReturnCodeNames = {'success', 'failure'};

  // Names of all declared outputs (the map's values), without the default.
  Set<String> get declaredNames => map.values.toSet();

  // All channel names exposed by this node, including the optional default.
  Set<String> get allChannelNames => {...declaredNames, ?defaultName};

  // The channel a new drag-to-link edge should consume by default:
  // [defaultName] when declared, otherwise the first declared output, otherwise
  // null when no channels exist. Callers fall back to the implicit `output`
  // channel when the source has no outputs block at all.
  String? get defaultChannelName {
    if (defaultName != null) return defaultName;
    if (map.isNotEmpty) return map.values.first;
    return null;
  }

  ScriptOutputs copyWith({
    String? mode,
    Map<String, String>? map,
    String? Function()? defaultName,
    String? Function()? expression,
  }) {
    return ScriptOutputs(
      mode: mode ?? this.mode,
      map: map ?? this.map,
      defaultName: defaultName != null ? defaultName() : this.defaultName,
      expression: expression != null ? expression() : this.expression,
      typedFields: typedFields,
    );
  }

  factory ScriptOutputs.fromYaml(Map raw) {
    final mode = raw['mode'] as String? ?? 'return_code';
    final rawMap = raw['map'];
    final map = <String, String>{};
    if (rawMap is Map) {
      for (final entry in rawMap.entries) {
        map['${entry.key}'] = '${entry.value}';
      }
    }
    return ScriptOutputs(
      mode: mode,
      map: map,
      defaultName: raw['default'] as String?,
      expression: raw['expression'] as String?,
      typedFields: <String, dynamic>{
        for (final entry in raw.entries)
          if (!_routingKeys.contains('${entry.key}'))
            '${entry.key}': entry.value,
      },
    );
  }

  static const Set<String> _routingKeys = {
    'mode',
    'map',
    'default',
    'expression',
  };

  // Emits a YAML-ready map. Keys are written in canonical order so saved
  // pipelines diff predictably.
  Map<String, dynamic> toYamlMap() {
    final result = <String, dynamic>{
      'mode': mode,
      'map': <String, dynamic>{
        for (final entry in map.entries) entry.key: entry.value,
      },
    };
    if (defaultName != null) result['default'] = defaultName;
    if (expression != null) result['expression'] = expression;
    result.addAll(typedFields);
    return result;
  }

  @override
  bool operator ==(Object other) =>
      other is ScriptOutputs &&
      other.mode == mode &&
      _mapEquals(other.map, map) &&
      other.defaultName == defaultName &&
      other.expression == expression &&
      _typedFieldsEqual(other.typedFields, typedFields);

  @override
  int get hashCode =>
      Object.hash(mode, _mapHash(map), defaultName, expression, typedFields.length);

  static bool _typedFieldsEqual(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) || '${b[entry.key]}' != '${entry.value}') {
        return false;
      }
    }
    return true;
  }

  static bool _mapEquals(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static int _mapHash(Map<String, String> m) {
    var h = 0;
    for (final entry in m.entries) {
      h = h ^ Object.hash(entry.key, entry.value);
    }
    return h;
  }
}

// Single source of truth for the REQ-PIPELINE-020 / REQ-UI-023 output-routing
// schema rules. Used by [OutputsSection] (inline panel feedback) and
// [PipelineEditorController] (save-block) so the two surfaces cannot drift
// when a new rule is added.
class ScriptOutputsValidator {
  ScriptOutputsValidator._();

  // REQ-UI-023 feedback Bug #5: under `return_code` mode the runtime in
  // `runner._match_return_code` only matches integer-literal keys (compared
  // against the exit code via `int()`) or the reserved words `success`/
  // `failure`. Free-form strings parse fine but the runtime never selects
  // them, producing a silent dead branch.
  static final RegExp returnCodePatternGrammar =
      RegExp(r'^(success|failure|\d+)$');

  // Per-row pattern grammar check. Used by [OutputsSection] for the
  // [InputDecoration.errorText] on each pattern field so the user sees
  // Material's standard red outline + inline hint when an unreachable
  // pattern is typed. Returns null when [pattern] is acceptable for [mode].
  static String? patternError(String pattern, String mode) {
    if (pattern.isEmpty) return null;
    if (mode == 'return_code' && !returnCodePatternGrammar.hasMatch(pattern)) {
      return "Must be an integer or 'success'/'failure'";
    }
    return null;
  }

  // Cross-row / cross-node invariants on a fully-composed [outputs] block.
  // Returns the first violation as a short human-readable string, or null
  // when valid.
  //
  // Rules:
  //   - Reserved-word rule (REQ-PIPELINE-020 AC-006 / REQ-UI-023 AC-002):
  //     `success`/`failure` may only appear as pattern keys under
  //     `return_code` mode.
  //   - Duplicate-name rule (AC-002): declared output names plus the
  //     optional default must be pairwise distinct.
  //   - Dangling-reference rule (AC-004): every channel a downstream
  //     `input` references must be declared on the source's outputs block.
  //
  // Pass [nodeDisplayName] to prefix every violation with "Node '<name>': "
  // (used when the controller iterates over all nodes and the banner needs
  // to identify which node failed); pass null when validating a single
  // node from the panel section (messages stay capitalised for standalone
  // context).
  //
  // Per-row return_code grammar violations are NOT included here — they are
  // surfaced inline by the [OutputsSection] via [patternError]. Use
  // [validateForSave] when grammar must also gate the save.
  static String? validateCrossRowInvariants({
    required ScriptOutputs outputs,
    required Set<String> referencedOutputs,
    String? nodeDisplayName,
  }) {
    String wrap(String body) => nodeDisplayName == null
        ? '${body[0].toUpperCase()}${body.substring(1)}'
        : "Node '$nodeDisplayName': $body";

    if (outputs.mode != 'return_code') {
      for (final pattern in outputs.map.keys) {
        if (ScriptOutputs.reservedReturnCodeNames.contains(pattern)) {
          return wrap("pattern '$pattern' is reserved for return_code mode");
        }
      }
    }
    final seen = <String>{};
    for (final name in outputs.map.values) {
      if (!seen.add(name)) {
        return wrap("duplicate output name '$name'");
      }
    }
    final defaultName = outputs.defaultName;
    if (defaultName != null && !seen.add(defaultName)) {
      return wrap("duplicate output name '$defaultName'");
    }
    final declared = outputs.allChannelNames;
    for (final channel in referencedOutputs) {
      if (!declared.contains(channel)) {
        return wrap("output '$channel' is still referenced downstream");
      }
    }
    return null;
  }

  // Full save-time validation: per-row return_code grammar plus the cross-row
  // invariants. Used by [PipelineEditorController.save] as the authoritative
  // gate before YAML hits disk and the engine's Fail Fast registration check.
  // The grammar violation message is more verbose than [patternError]'s
  // because it appears in a banner rather than under a single field.
  static String? validateForSave({
    required ScriptOutputs outputs,
    required Set<String> referencedOutputs,
    required String nodeDisplayName,
  }) {
    if (outputs.mode == 'return_code') {
      for (final pattern in outputs.map.keys) {
        if (!returnCodePatternGrammar.hasMatch(pattern)) {
          return "Node '$nodeDisplayName': pattern '$pattern' is unreachable "
              "under return_code mode; expected an integer exit code or "
              "'success'/'failure'";
        }
      }
    }
    return validateCrossRowInvariants(
      outputs: outputs,
      referencedOutputs: referencedOutputs,
      nodeDisplayName: nodeDisplayName,
    );
  }
}

// Editable node in the pipeline editor.
// Unlike [DagNode] (runtime monitoring), this carries the full set of
// type-specific properties taken from the pipeline YAML schema.
//
// [id] is the immutable UUID used for edge references and all server-side
// operations. [name] is the optional user-friendly display label; when absent,
// [displayName] falls back to [mapKey] (the human-assigned short id) — never
// the raw [id] UUID (REQ-UI-028).
@immutable
class EditorNode {
  // REQ-EXTENSION-026: the closed key set of the node-level `retry:` block,
  // in the order [serialize] emits them. Mirrors the engine's
  // `_validate_retry_config`, which requires exactly these three keys.
  static const List<String> retryKeys = ['max_attempts', 'from', 'when'];

  const EditorNode({
    required this.id,
    required this.type,
    String? mapKey,
    this.name,
    // REQ-UI-077: true when [name] was synthesised by the loader for a node
    // whose YAML omitted `name:`, rather than written by the author. A
    // synthesised name is a display default only and is never serialised back
    // — omitting `name:` is the canonical form, so writing it would make the
    // editor a second writer of authorial content.
    this.nameIsSynthesized = false,
    this.label,
    this.group,
    this.contract,
    this.prompt,
    this.promptFile,
    this.selectedPromptSource,
    this.promptSourceDrafts = const {},
    this.removedType,
    this.script,
    this.model,
    this.context,
    this.baseSession,
    this.additionalContext,
    this.input,
    this.inputBlock,
    this.hitlBlock,
    this.inputMapParam,
    this.converge,
    this.runLane,
    this.maxConcurrentRuns,
    this.onCapReached,
    this.condition,
    this.retry,
    this.pipelineRef,
    this.pipelineInputs,
    this.outputs,
    this.typedOutputs,
    // REQ-UI-042: declarative `when` gate expression (REQ-PIPELINE-021). A
    // top-level string on any node type; null when the node is unconditional.
    this.when,
    // REQ-PIPELINE-086: sibling `when_false: prune | continue` field.
    this.whenFalse,
    // REQ-UI-035: `interactive: true` from REQ-PIPELINE-027, shown as Line 3
    // config hint on the editor surface. Null when absent in YAML (= false).
    this.interactive,
    // Static fan-out item list (REQ-PIPELINE-012). Non-null with [isDynamic]
    // false for a static fan-out; null for a dynamic fan-out or a non-fan-out
    // node. Mutually exclusive with [isDynamic] per REQ-PIPELINE-017 AC-001 —
    // the engine rejects a node declaring both.
    this.items,
    // Dynamic fan-out flag (REQ-PIPELINE-017). True when the YAML declares
    // `dynamic: true`; false for a static fan-out or any non-fan-out node.
    this.isDynamic = false,
    // Fan-out execution policy (`fail_fast` | `partial_success`), emitted
    // under the YAML `policy:` key. Null when absent.
    this.fanOutPolicy,
    // REQ-BUG-005: declares this node's output as the pipeline's run result
    // (schema `result: boolean`, default false). Modelled explicitly (like
    // [interactive]) rather than folded into [extraFields] because it is a
    // documented, stable schema property.
    this.result,
    // REQ-BUG-005 AC-002: every top-level YAML key this class does not
    // itself model, carried verbatim so the serializer can never silently
    // drop a schema-valid key it doesn't know about (e.g. `capabilities`,
    // `headline`, `produces`, `as`). Null when the source YAML had no such
    // keys.
    this.extraFields,
    // REQ-BUG-022: the `prefab:` reference of a prefab instance. Null for a
    // node that is not a prefab instance.
    this.prefabRef,
    // REQ-BUG-022: true when the source YAML declared `type:` itself. A prefab
    // instance that did not declare it is saved without `type:`, because an
    // instance `type:` overrides the prefab's own in the engine merge.
    this.typeDeclared = true,
    // REQ-BUG-022: true when [type] is only a layout placeholder because the
    // prefab's real type could not be resolved (no declared type, and the
    // server sent none).
    this.prefabUnresolved = false,
  }) : mapKey = mapKey ?? id;

  final String id;
  // REQ-PIPELINE-029 short ID used as the YAML dict key on serialize.
  //
  // For nodes loaded from YAML this is the original map key the author
  // typed (e.g. `main`, `describe`, `validate`). For nodes added via the
  // canvas / `+` button this falls back to [id] — fresh nodes get a
  // short-id-shaped id (`new_node_<n>`) so they round-trip cleanly.
  //
  // Hand-written demos with explicit `uuid:` sidecars have [mapKey] !=
  // [id]: [id] is the uuid (used for canvas edge resolution and
  // canonical `${nodes.<id>.<channel>}` storage) and [mapKey] is the
  // short ID (used for the YAML dict key and the human-readable
  // `${nodes.<mapKey>.<channel>}` form on save).
  //
  // REQ-PIPELINE-029 requires the YAML dict key match `^[a-z][a-z0-9_]*$`
  // and rejects uuid-shaped keys at engine-registration time.
  final String mapKey;
  final DagNodeKind type;
  // User-editable friendly name. Null means the node has no custom name and
  // the human-assigned [mapKey] short id is used as the display label
  // (never the raw uuid — REQ-UI-028).
  final String? name;
  // REQ-UI-077 provenance flag for [name]: true only when the loader supplied a
  // default for a node whose YAML omitted `name:`. Serialisation writes `name:`
  // only for an authored name, so opening a canonical pipeline and saving it
  // reproduces the author's omit-if-default form.
  final bool nameIsSynthesized;
  // HITL prompt label shown to the human reviewer in the input screen.
  final String? label;
  // REQ-UI-131 AC-008: name of the display group this node belongs to. A
  // string in a valid pipeline; any other declared value is held as it was
  // written, so a save never drops it and the engine can still refuse it.
  final Object? group;
  // Contract name declared on agent/agent_router nodes (REQ-PIPELINE-039). The active
  // binding file maps the contract to a concrete <pack>:<agent> implementation.
  // Replaces the retired `skill:` field, which the engine no longer accepts.
  final String? contract;
  // REQ-PIPELINE-036 inline-prompt agent instructions. Composes with
  // [contract] on agent nodes — the amended engine passes the prompt as
  // additional instructions alongside the workflow invocation — so
  // [fromYamlEntry] preserves a both-set agent node verbatim. The one
  // load-time normalization drops an empty or whitespace-only prompt on an
  // agent node (engine-invalid) so a real contract survives (AC-008a). The
  // property panel's mode switch is a separate, either/or v1 editing model
  // that clears the field the selected mode does not use. Kept verbatim on
  // non-agent node types.
  final String? prompt;

  // REQ-UI-139 file-sourced agent instructions: a pack address whose file
  // contents the engine reads as the prompt when the node runs. Mutually
  // exclusive with [prompt] on the engine side; the editor's three-way
  // source control keeps only the active mode's key.
  final String? promptFile;

  // REQ-UI-139 AC-001: the agent prompt source the user selected, and the
  // values of the sources that are not active, so a switch back restores what
  // was authored even after the panel was rebuilt. Editor-session state only:
  // [toYamlMap] never emits either.
  final AgentPromptSource? selectedPromptSource;
  final Map<AgentPromptSource, String> promptSourceDrafts;

  // REQ-UI-139 AC-002: the `type:` token of a node that still declares the
  // removed [removedScriptWithContextType]. Such a node is shown as the agent
  // node that replaces it, while its token and its `script:` are saved back
  // unchanged until the user replaces it ([withRemovedTypeReplaced]). Null for
  // every node of a supported type.
  final String? removedType;
  final String? script;
  final String? model;
  final String? context;
  // REQ-PIPELINE-078: names which prior agent (or contract-bound logic)
  // session a `shared`-context node resumes. `predecessor` (or the field
  // omitted) is the chain default -- the first declared upstream; a node id
  // resumes that node's session instead. Only meaningful when [context] is
  // `shared`.
  final String? baseSession;
  final String? additionalContext;
  // Upstream-reference string used for edge drawing and the property panel
  // text field. For non-HITL nodes this is the canonical `<node>.<channel>`
  // value emitted directly under the YAML `input` key. For HITL nodes this
  // mirrors the `from` field inside the structured input block declared by
  // REQ-PIPELINE-018; the block's other metadata (input_id, label, type)
  // is preserved in [inputBlock] so the YAML round-trips faithfully.
  final String? input;
  // Raw `input:` mapping from YAML. Either the REQ-PIPELINE-018 legacy
  // annotation block (with `input_id`, `label`, `type`, `from`) or the
  // REQ-PIPELINE-028/037 param->expression edge map. Null when `input:`
  // is a string or absent. The serializer re-emits this map verbatim; for
  // the legacy shape only it syncs the `from` field from [input].
  final Map<String, dynamic>? inputBlock;
  // Top-level `hitl:` block (REQ-PIPELINE-037). Carries `input_id`,
  // `label`, `type` on HITL nodes that use the new map-form `input:`.
  // Null for every non-HITL node and for HITL nodes still using the
  // legacy REQ-PIPELINE-018 shape.
  final Map<String, dynamic>? hitlBlock;
  // REQ-PIPELINE-028 input_map param name (REQ-UI-023 AC-006 amendment).
  //
  // Non-null when this node's `input:` was loaded as the map form
  // `{<param>: "${nodes.<id>.<channel>}"}` (the canonical REQ-PIPELINE-028
  // form the engine emits). Carries the original param key (typically
  // `upstream_output`) so the serializer can round-trip the map without
  // collapsing it to the legacy string form or — worse — injecting HITL
  // `from` keys into it. Null for nodes that were loaded as bare-string
  // `input:` (legacy form), HITL blocks, or have no input at all.
  final String? inputMapParam;
  // Merge-node `converge:` list (logic-branch convergence). Each entry is a
  // `<source>.<channel>` upstream reference; the engine requires at least two.
  // Loaded verbatim and canonicalised to source uuids in the parser (like
  // [input]) so the canvas can draw the converging edges, then resolved back
  // to the source [mapKey] on serialize. Null for non-merge nodes and for
  // merge nodes that use the `input:` sync-barrier form instead. Dropping it
  // on round-trip leaves the merge node with no upstream and triggers the
  // engine's "requires either 'input' ... or a 'converge' list" FATAL
  // (bug-006).
  final List<String>? converge;
  // Concurrency lane the engine uses for runs originating at this entry-point
  // node (start / entry-point watch). Serialized as the YAML `run_lane` key.
  // Renamed from `branch` to disambiguate it from a git branch; the value is
  // an engine run-lane name, not a VCS ref.
  final String? runLane;
  final int? maxConcurrentRuns;
  final String? onCapReached;
  final Map<String, dynamic>? condition;
  // Bounded-retry declaration on the deciding node: `{max_attempts, from,
  // when}` (REQ-EXTENSION-026). `from` names the re-entry node id; `when`
  // is an expression over this node's own typed outputs. Held as a raw map
  // (like [condition]) rather than decomposed into typed fields — the editor
  // offers a raw field-group in the property panel, not per-field widgets.
  // Null when the node declares no retry.
  //
  // Unlike [condition], the key set is CLOSED: the engine's
  // `_validate_retry_config` requires all three keys and rejects any other,
  // so an unknown key is not "extra metadata to preserve" but a pipeline the
  // server refuses to start. [retryKeys] is that set and [serialize] drops
  // anything outside it rather than round-tripping a block back to a file
  // that would then FATAL at startup.
  final Map<String, dynamic>? retry;
  // Name of the sub-pipeline to invoke (pipeline node type only).
  final String? pipelineRef;
  // Call-site `inputs:` block on a `pipeline` node — the parameter bindings
  // the parent supplies to the sub-pipeline. Distinct from [inputBlock], which
  // is the singular `input:` edge map. The editor exposes no authoring UX for
  // it; the raw map is preserved verbatim so the round-trip does not strip the
  // bindings and leave the sub-pipeline's `${pipeline.*}` references
  // unsatisfied (the engine rejects that at registration). Null when absent.
  final Map<String, dynamic>? pipelineInputs;
  // REQ-PIPELINE-020 / REQ-UI-023 AC-001: script-node output routing.
  // Null when the node does not declare outputs (single implicit `output`
  // channel as today). Non-null for nodes that route to multiple downstream
  // channels.
  final ScriptOutputs? outputs;
  // REQ-PIPELINE-032 typed output schema: the `outputs:` block when it is a
  // typed schema (a map of `key: {type, values?, required?}`) rather than the
  // REQ-PIPELINE-020 routing block (distinguished by the absence of a `mode:`
  // key). The editor does not model this block structurally yet; it preserves
  // the raw map verbatim so the serializer round-trips it faithfully. Null when
  // the node declares no typed-output block.
  final Map<String, dynamic>? typedOutputs;
  // REQ-UI-042: declarative conditional-execution gate (REQ-PIPELINE-021).
  // Composed by the property panel's Conditional execution section as either
  // `config.<key>` (truthy) or `config.<key> <op> <literal>`. Null means the
  // node has no gate and always runs. Applies to every node type, so it is
  // serialized outside the type-specific `switch`.
  final String? when;
  // REQ-PIPELINE-086: sibling `when_false: prune | continue` field. Null
  // means the node omits it (today's default prune behaviour); only
  // meaningful alongside a non-null [when]. Serialized immediately after
  // `when` for the same reason [when] is serialized outside the
  // type-specific `switch` -- it applies to every node type.
  final String? whenFalse;
  // REQ-UI-035 fields.
  final bool? interactive;
  // Static fan-out item list; each entry is one spawned branch. Null for a
  // dynamic fan-out (spawn count is decided at runtime) or a non-fan-out node.
  final List<String>? items;
  // True when this fan-out spawns branches dynamically from its upstream
  // output (`dynamic: true`) rather than from a static [items] list.
  final bool isDynamic;
  final String? fanOutPolicy;
  // REQ-BUG-005: run-result flag (schema `result: boolean`). True marks this
  // node's output as (one of) the pipeline's run result; null/false means
  // unmarked. Mirrors the [interactive] omit-if-false emission convention.
  final bool? result;
  // REQ-BUG-005 AC-002: node-level YAML keys not modelled by any field
  // above, preserved verbatim across parse and serialize. Never contains a
  // key this class already models explicitly — see
  // [EditorNode.fromYamlEntry]'s `_knownNodeKeys` set. Null (never empty)
  // when the source YAML declared no unmodelled keys.
  final Map<String, dynamic>? extraFields;
  final String? prefabRef;
  final bool typeDeclared;
  final bool prefabUnresolved;

  // Display label shown on the canvas and property panel header.
  //
  // REQ-UI-028: falls back to the human-assigned [mapKey] (the REQ-PIPELINE-029
  // short id, e.g. `describe`) — never the internal [id], which may be a raw
  // UUID for hand-written pipelines carrying a `uuid:` sidecar. UUIDs stay
  // canonical for edge resolution and the state DB but must never surface in
  // any user-visible editor string.
  String get displayName => name ?? mapKey;

  // REQ-UI-035 Line-2 `over:` display expression, derived from the fan-out
  // spawn config so it stays a single source of truth: `dynamic` for a dynamic
  // fan-out, the comma-joined item list for a static one, or null when neither
  // applies (a non-fan-out node or an empty item list).
  String? get fanOutOver {
    if (isDynamic) return 'dynamic';
    final list = items;
    if (list != null && list.isNotEmpty) return list.join(', ');
    return null;
  }

  EditorNode copyWith({
    String? id,
    String? mapKey,
    DagNodeKind? type,
    String? Function()? name,
    // REQ-UI-077: omitted alongside a [name] override means the new name is
    // authored — a rename through the editor clears the synthesised flag.
    bool? nameIsSynthesized,
    String? Function()? label,
    Object? Function()? group,
    String? Function()? contract,
    String? Function()? prompt,
    String? Function()? promptFile,
    AgentPromptSource? selectedPromptSource,
    Map<AgentPromptSource, String>? promptSourceDrafts,
    String? Function()? removedType,
    String? Function()? script,
    String? Function()? model,
    String? Function()? context,
    String? Function()? baseSession,
    String? Function()? additionalContext,
    String? Function()? input,
    Map<String, dynamic>? Function()? inputBlock,
    Map<String, dynamic>? Function()? hitlBlock,
    String? Function()? inputMapParam,
    List<String>? Function()? converge,
    String? Function()? runLane,
    int? Function()? maxConcurrentRuns,
    String? Function()? onCapReached,
    Map<String, dynamic>? Function()? condition,
    Map<String, dynamic>? Function()? retry,
    String? Function()? pipelineRef,
    ScriptOutputs? Function()? outputs,
    String? Function()? when,
    String? Function()? whenFalse,
    bool? Function()? interactive,
    List<String>? Function()? items,
    bool? isDynamic,
    String? Function()? fanOutPolicy,
    bool? Function()? result,
  }) {
    return EditorNode(
      id: id ?? this.id,
      mapKey: mapKey ?? this.mapKey,
      type: type ?? this.type,
      name: name != null ? name() : this.name,
      nameIsSynthesized:
          nameIsSynthesized ?? (name != null ? false : this.nameIsSynthesized),
      label: label != null ? label() : this.label,
      group: group != null ? group() : this.group,
      contract: contract != null ? contract() : this.contract,
      prompt: prompt != null ? prompt() : this.prompt,
      promptFile: promptFile != null ? promptFile() : this.promptFile,
      selectedPromptSource: selectedPromptSource ?? this.selectedPromptSource,
      promptSourceDrafts: promptSourceDrafts ?? this.promptSourceDrafts,
      removedType: removedType != null ? removedType() : this.removedType,
      script: script != null ? script() : this.script,
      model: model != null ? model() : this.model,
      context: context != null ? context() : this.context,
      baseSession: baseSession != null ? baseSession() : this.baseSession,
      additionalContext:
          additionalContext != null ? additionalContext() : this.additionalContext,
      input: input != null ? input() : this.input,
      inputBlock: inputBlock != null ? inputBlock() : this.inputBlock,
      hitlBlock: hitlBlock != null ? hitlBlock() : this.hitlBlock,
      inputMapParam:
          inputMapParam != null ? inputMapParam() : this.inputMapParam,
      converge: converge != null ? converge() : this.converge,
      runLane: runLane != null ? runLane() : this.runLane,
      maxConcurrentRuns:
          maxConcurrentRuns != null ? maxConcurrentRuns() : this.maxConcurrentRuns,
      onCapReached: onCapReached != null ? onCapReached() : this.onCapReached,
      condition: condition != null ? condition() : this.condition,
      retry: retry != null ? retry() : this.retry,
      pipelineRef: pipelineRef != null ? pipelineRef() : this.pipelineRef,
      pipelineInputs: pipelineInputs,
      outputs: outputs != null ? outputs() : this.outputs,
      typedOutputs: typedOutputs,
      when: when != null ? when() : this.when,
      whenFalse: whenFalse != null ? whenFalse() : this.whenFalse,
      interactive: interactive != null ? interactive() : this.interactive,
      items: items != null ? items() : this.items,
      isDynamic: isDynamic ?? this.isDynamic,
      fanOutPolicy: fanOutPolicy != null ? fanOutPolicy() : this.fanOutPolicy,
      result: result != null ? result() : this.result,
      // No override parameter, like [pipelineInputs]/[typedOutputs] above:
      // the editor offers no authoring UX for unmodelled keys, so every
      // `copyWith` call carries them over from the receiver unconditionally
      // (AC-003).
      extraFields: extraFields,
      prefabRef: prefabRef,
      typeDeclared: typeDeclared,
      prefabUnresolved: prefabUnresolved,
    );
  }

  // REQ-BUG-005 AC-002: every top-level node YAML key [fromYamlEntry] reads
  // explicitly below. Any key present in the source YAML that is NOT in this
  // set is captured verbatim into [extraFields] instead of being silently
  // dropped. Keep this set in lockstep with the fields [fromYamlEntry] reads
  // and [toYamlMap] emits — a key added to one side without the other either
  // reintroduces silent data loss (missing here) or double-emits the key
  // (missing from [toYamlMap]'s own emission).
  static const Set<String> _knownNodeKeys = {
    'uuid', 'type', 'name', 'label', 'group', 'contract', 'skill', 'prompt',
    'prompt_file', 'script', 'model', 'context', 'base_session', 'additional_context', 'when', 'when_false', 'input', 'hitl',
    'run_lane', 'max_concurrent_runs', 'on_cap_reached', 'condition', 'retry',
    'pipeline', 'inputs', 'outputs', 'interactive', 'items', 'dynamic',
    'policy', 'converge', 'result', 'prefab',
  };

  // REQ-BUG-022: [resolvedPrefabType] is the engine type the server resolved
  // for a prefab instance that does not declare `type:` itself.
  factory EditorNode.fromYamlEntry(
    String nodeId,
    Map<String, dynamic> yaml, {
    String? resolvedPrefabType,
  }) {
    final declaredType = yaml['type'] as String?;
    final prefabRef = yaml['prefab'] as String?;
    final prefabUnresolved =
        prefabRef != null && declaredType == null && resolvedPrefabType == null;
    final typeStr = declaredType ?? resolvedPrefabType ?? 'agent';
    final kind = _kindFromYamlType(typeStr);
    return _fromYamlEntryOfKind(
      nodeId,
      yaml,
      typeStr: typeStr,
      kind: kind,
      prefabRef: prefabRef,
      typeDeclared: declaredType != null,
      prefabUnresolved: prefabUnresolved,
    );
  }

  /// The agent node that replaces a node of a removed type (REQ-UI-139
  /// AC-002): the former `script:` file becomes the `prompt_file:`, and every
  /// other field carries over. Returns this node when its type is supported.
  EditorNode withRemovedTypeReplaced() {
    if (removedType == null) return this;
    return copyWith(
      removedType: () => null,
      selectedPromptSource: AgentPromptSource.promptFile,
      promptFile: () => promptFile ?? script,
      script: () => null,
    );
  }

  static DagNodeKind _kindFromYamlType(String typeStr) {
    return switch (typeStr) {
      'start' => DagNodeKind.start,
      'watch' => DagNodeKind.watch,
      'agent' => DagNodeKind.agent,
      'script' => DagNodeKind.script,
      removedScriptWithContextType => DagNodeKind.agent,
      'agent_router' => DagNodeKind.agentRouter,
      // The name this type had before artalized REQ-PIPELINE-132. A
      // file that still declares it opens as a router and saves under the new name.
      'logic' => DagNodeKind.agentRouter,
      'hitl' => DagNodeKind.hitl,
      'fan-out' => DagNodeKind.fanOut,
      'merge' => DagNodeKind.merge,
      'pipeline' => DagNodeKind.pipeline,
      // REQ-BUG-005: `review` was missing from this switch entirely, so
      // every `type: review` node silently reclassified as `agent` on load
      // and saved back as `type: agent` — turning a human approve/reject
      // gate into a plain agent node on the very first open+save. Caught by
      // the AC-004 enumeration sweep against `example-review.yaml` /
      // `review-gate.yaml`, both of which declare `type: review` nodes.
      'review' => DagNodeKind.review,
      _ => DagNodeKind.agent,
    };
  }

  static EditorNode _fromYamlEntryOfKind(
    String nodeId,
    Map<String, dynamic> yaml, {
    required String typeStr,
    required DagNodeKind kind,
    required String? prefabRef,
    required bool typeDeclared,
    required bool prefabUnresolved,
  }) {
    // uuid field takes precedence; fall back to the YAML map key for legacy pipelines.
    final uuid = yaml['uuid'] as String? ?? nodeId;
    // Read name as-is; null means the parser/migration layer will assign a default.
    final name = yaml['name'] as String?;
    // `input` can be one of:
    //   - String: legacy / non-HITL nodes; the value is the upstream
    //     reference (`<node>.<channel>`) emitted directly under the
    //     YAML `input` key.
    //   - Map with HITL keys (`input_id`/`label`/`type` — REQ-PIPELINE-018):
    //     the block carries HITL metadata plus an optional `from` field
    //     that expresses the upstream reference.
    //   - Map without HITL keys (REQ-PIPELINE-028 input_map — AC-006
    //     amendment): a single-param mapping
    //     `{<param>: "${nodes.<id>.<channel>}"}` the engine canonicalised
    //     to. The editor surfaces the upstream ref to the panel's Input
    //     field and remembers the param key in [inputMapParam] so the
    //     serializer can round-trip the map without collapsing it.
    // All three forms must round-trip through the editor without crashing
    // or corrupting the saved YAML.
    String? inputRef;
    Map<String, dynamic>? inputBlock;
    String? inputMapParam;
    final rawInput = yaml['input'];
    if (rawInput is String) {
      inputRef = rawInput;
    } else if (rawInput is Map) {
      final block = Map<String, dynamic>.from(rawInput);
      final looksLikeHitl = block.containsKey('input_id') ||
          block.containsKey('label') ||
          block.containsKey('type');
      if (looksLikeHitl) {
        // Legacy REQ-PIPELINE-018 HITL block: keep block verbatim and
        // sync the edge from the optional `from` field.
        inputBlock = block;
        final from = block['from'];
        if (from is String) {
          inputRef = from;
        }
      } else {
        // REQ-PIPELINE-028 input_map form (REQ-UI-023 AC-006). Take the
        // first param whose value is a `${nodes.<id>.<channel>}` expression;
        // remember the param key in [inputMapParam] so the serializer can
        // round-trip the map, and surface the bare ref (`<id>.<channel>`)
        // so the panel's Input field shows the upstream edge.
        for (final entry in block.entries) {
          final value = entry.value;
          String? candidateRef;
          if (value is String) {
            candidateRef = value;
          } else if (value is Map && value['from'] is String) {
            // REQ-EXTENSION-026 object-form `input:` value:
            // `{from: "${nodes.<id>.<key>}", when: "<expr>"}` -- a
            // deterministic per-edge condition alongside the upstream
            // reference. The `when` clause is not itself decomposed; the
            // whole per-param block is preserved verbatim below so the
            // condition round-trips, while [inputRef]/[inputMapParam] are
            // still derived from `from` so the canvas can draw the edge.
            candidateRef = value['from'] as String;
          }
          if (candidateRef != null) {
            final match = _nodeRefPattern.firstMatch(candidateRef);
            if (match != null) {
              inputMapParam = entry.key;
              inputRef = '${match.group(1)}.${match.group(2)}';
              break;
            }
          }
        }
        // When the map carries multiple entries (e.g., `target_branch` and
        // `mode` on a multi-input node), store the full block verbatim so
        // secondary params survive the YAML round-trip. The serializer syncs
        // only the primary param (keyed by [inputMapParam]) back to the
        // current [input] ref; all other entries are re-emitted as-is.
        //
        // REQ-UI-067 Task 02: a single-entry map whose lone value is a full
        // `${...}` expression token that isn't a `${nodes....}` reference
        // (e.g. `${pipeline.scope}`) has no upstream NODE to draw an edge
        // from, but it is still a genuine engine-resolved expression --
        // `resolve_expression` handles the `pipeline` scope on an input_map
        // value (`_has_structured_params`, `engine.py:1099`). Round-trip it
        // verbatim through the Input field: remember the param key and show
        // the raw token as-is, and leave [inputBlock] null so the serializer
        // re-emits through the normal `inputMapParam`/[inputRef] path
        // instead of the verbatim-preserve branch below.
        if (inputMapParam == null && block.length == 1) {
          final entry = block.entries.single;
          final value = entry.value;
          if (value is String && _isExpressionToken(value)) {
            inputMapParam = entry.key;
            inputRef = value;
          }
        }
        // REQ-BUG-005: a single-entry map has no upstream NODE to draw an
        // edge from — and so no [inputMapParam] match — when its value uses
        // one of the schema's other `input:` expression forms instead of
        // `${nodes.<id>.<channel>}`: `${pipeline.<input_id>}` (a declared
        // pipeline input/variable), `${item.<key>}` (a fan-out item), or
        // `${<name>.value|index}` (a named fan-out iteration scope). Without
        // this branch such a block was silently dropped in its entirety —
        // caught by the AC-004 enumeration sweep against `scoped-review.yaml`
        // (`${pipeline.scope}`) and `monitor.yaml` (`${pipeline.target_run_id}`).
        // REQ-EXTENSION-026: a single-entry map whose one value is itself an
        // object-form `{from, when}` block (a deterministic edge condition)
        // also needs [inputBlock] preserved -- otherwise the `when` clause,
        // which [inputMapParam] alone cannot carry, is silently dropped on
        // save even though [inputRef]/[inputMapParam] were derived from it.
        //
        // The Task 02 branch above already handles the single-entry
        // `${...}`-token case by round-tripping it through [inputMapParam] /
        // [inputRef] instead, so this branch only still fires for a
        // multi-entry block, a single-entry object-form value, or a
        // single-entry value that is not a full expression token, such as a
        // sentence with a node reference in it.
        final primaryValue = block[inputMapParam];
        final primaryValueIsOnlyReference =
            primaryValue is String &&
            _nodeRefPattern.stringMatch(primaryValue) == primaryValue;
        final isPipelineToken = inputMapParam != null && inputRef == primaryValue;
        if (block.length > 1 ||
            !(primaryValueIsOnlyReference || isPipelineToken)) {
          inputBlock = block;
        }
      }
    }
    final rawHitl = yaml['hitl'];
    final hitlBlock = rawHitl is Map ? Map<String, dynamic>.from(rawHitl) : null;
    // Parse the optional `outputs` block. It carries one of two shapes,
    // disambiguated by the presence of a `mode:` key: the REQ-PIPELINE-020
    // routing block (with `mode`) maps to [ScriptOutputs]; the REQ-PIPELINE-032
    // typed output schema (without `mode`) is preserved verbatim in
    // [typedOutputs] for faithful round-trip. Absence of `outputs:` keeps both
    // null so the canvas falls back to the single implicit edge.
    final rawOutputs = yaml['outputs'];
    final hasRoutingMode = rawOutputs is Map && rawOutputs.containsKey('mode');
    final outputs =
        hasRoutingMode ? ScriptOutputs.fromYaml(rawOutputs) : null;
    final typedOutputs = (rawOutputs is Map && !hasRoutingMode)
        ? Map<String, dynamic>.from(rawOutputs)
        : null;
    // REQ-UI-035: parse `interactive` for agent/script line-3 config hint.
    final rawInteractive = yaml['interactive'];
    final interactive = rawInteractive is bool ? rawInteractive : null;
    // Fan-out spawn config (REQ-PIPELINE-012 / REQ-PIPELINE-017). A dynamic
    // fan-out declares `dynamic: true` and carries no item list; a static
    // fan-out declares an inline `items:` sequence. The two are mutually
    // exclusive — the engine rejects a node declaring both — so items are only
    // read when the node is not dynamic.
    List<String>? items;
    bool isDynamic = false;
    String? fanOutPolicy;
    if (kind == DagNodeKind.fanOut) {
      isDynamic = yaml['dynamic'] == true;
      if (!isDynamic) {
        final rawItems = yaml['items'];
        if (rawItems is List && rawItems.isNotEmpty) {
          items = rawItems.map((e) => e.toString()).toList();
        }
      }
      fanOutPolicy = yaml['policy'] as String?;
    }
    // Merge-node `converge:` list. Read every entry as a `<source>.<channel>`
    // string so the parser can canonicalise the source segment to a uuid and
    // draw the converging edges; emitted back on serialize (bug-006). Only
    // parsed for merge nodes — the engine ignores `converge:` elsewhere.
    List<String>? converge;
    if (kind == DagNodeKind.merge) {
      final rawConverge = yaml['converge'];
      if (rawConverge is List && rawConverge.isNotEmpty) {
        converge = rawConverge.map((e) => e.toString()).toList();
      }
    }
    // `contract` is canonical; fall back to the retired `skill:` key so
    // pre-rename user pipelines migrate cleanly on load.
    final contract = yaml['contract'] as String? ?? yaml['skill'] as String?;
    // REQ-UI-037 AC-008a: `contract:` and `prompt:` compose on agent nodes
    // (REQ-PIPELINE-036 amended form) — a contract supplies the workflow-pack
    // reference and an inline prompt layers pipeline-specific instructions on
    // top — so both are preserved verbatim; the loader never strips a valid
    // contract from an engine-valid both-set node. The one load-time
    // normalization: an empty or whitespace-only `prompt:` on an agent node is
    // engine-invalid (the engine rejects empty-prompt at startup), so it is
    // treated as absent and the contract stands alone — otherwise hand-edited
    // `prompt: ""` would round-trip YAML the engine rejects (bug-004). The
    // coercion is scoped to agent nodes; a non-agent node keeps its `prompt:`
    // value verbatim (bug-005).
    final rawPrompt = yaml['prompt'] as String?;
    final normalizedPrompt = (kind == DagNodeKind.agent &&
            rawPrompt != null &&
            rawPrompt.trim().isEmpty)
        ? null
        : rawPrompt;
    final rawPromptFile = yaml['prompt_file'] as String?;
    final normalizedPromptFile = (kind == DagNodeKind.agent &&
            rawPromptFile != null &&
            rawPromptFile.trim().isEmpty)
        ? null
        : rawPromptFile;
    // REQ-BUG-005: run-result flag. `false` is a genuine explicit value
    // (distinct from absent), mirroring how [interactive] is parsed above.
    final rawResult = yaml['result'];
    final result = rawResult is bool ? rawResult : null;
    // REQ-BUG-005 AC-002: capture every key this class does not model so it
    // round-trips verbatim instead of being silently dropped on save.
    final extraFields = <String, dynamic>{
      for (final entry in yaml.entries)
        if (!_knownNodeKeys.contains(entry.key)) entry.key: entry.value,
    };
    return EditorNode(
      id: uuid,
      // Preserve the YAML dict key the author typed (REQ-PIPELINE-029
      // short ID). Falls back to [uuid] only when the loader synthesises
      // a node without a YAML source — exercised by [copyWith] callers
      // that override [mapKey].
      mapKey: nodeId,
      type: kind,
      name: name,
      label: yaml['label'] as String?,
      group: yaml['group'],
      contract: contract,
      prompt: normalizedPrompt,
      promptFile: normalizedPromptFile,
      removedType: typeDeclared && typeStr == removedScriptWithContextType
          ? removedScriptWithContextType
          : null,
      script: yaml['script'] as String?,
      model: yaml['model'] as String?,
      context: yaml['context'] as String?,
      baseSession: yaml['base_session'] as String?,
      additionalContext: yaml['additional_context'] as String?,
      input: inputRef,
      inputBlock: inputBlock,
      hitlBlock: hitlBlock,
      inputMapParam: inputMapParam,
      converge: converge,
      runLane: yaml['run_lane'] as String?,
      maxConcurrentRuns: yaml['max_concurrent_runs'] as int?,
      onCapReached: yaml['on_cap_reached'] as String?,
      condition: yaml['condition'] is Map
          ? Map<String, dynamic>.from(yaml['condition'] as Map)
          : null,
      retry: yaml['retry'] is Map
          ? Map<String, dynamic>.from(yaml['retry'] as Map)
          : null,
      pipelineRef: yaml['pipeline'] as String?,
      // Preserve a `pipeline` node's call-site `inputs:` bindings verbatim.
      // Only meaningful on that node type; every other type uses the singular
      // `input:` edge map, already captured in [inputBlock].
      pipelineInputs: kind == DagNodeKind.pipeline && yaml['inputs'] is Map
          ? Map<String, dynamic>.from(yaml['inputs'] as Map)
          : null,
      outputs: outputs,
      typedOutputs: typedOutputs,
      // REQ-UI-042: the `when` gate is a plain top-level string on any node.
      when: yaml['when'] as String?,
      // REQ-PIPELINE-086: sibling `when_false: prune | continue` field.
      whenFalse: yaml['when_false'] as String?,
      interactive: interactive,
      items: items,
      isDynamic: isDynamic,
      fanOutPolicy: fanOutPolicy,
      result: result,
      extraFields: extraFields.isEmpty ? null : extraFields,
      prefabRef: prefabRef,
      typeDeclared: typeDeclared,
      prefabUnresolved: prefabUnresolved,
    );
  }

  // REQ-UI-067 Task 02: true when [value] is, in its entirety, one `${...}`
  // expression token (a `${nodes....}` node reference, a
  // `${pipeline.<name>}` variable/input reference, or any other engine
  // expression form) rather than a plain string or prose with an embedded
  // token.
  static bool _isExpressionToken(String value) =>
      value.startsWith(r'${') && value.endsWith('}') && value.length > 3;

  // REQ-UI-067 Task 02: wraps [ref] as a `${nodes.<ref>}` input_map value,
  // unless [ref] is already a full `${...}` expression token (the Task 02
  // pipeline-scope round-trip case), in which case it is emitted verbatim.
  // Without this guard a round-tripped `${pipeline.<name>}` [input] value
  // would double-wrap into the engine-invalid `${nodes.${pipeline.<name>}}`.
  // Both `toYamlMap()` wrap sites call this so they cannot drift apart.
  static String _wrapInputExpression(String ref) =>
      _isExpressionToken(ref) ? ref : '\${nodes.$ref}';

  static final RegExp _nodeRefPattern =
      RegExp(r'\$\{nodes\.([^.}]+)\.([^}]+)\}');

  // Points the first node reference in [value] to [ref] and keeps the text
  // around it: an input can be a sentence that contains the reference.
  static String _withNodeReference(Object? value, String ref) {
    final expression = _wrapInputExpression(ref);
    return value is String && _nodeRefPattern.hasMatch(value)
        ? value.replaceFirstMapped(_nodeRefPattern, (_) => expression)
        : expression;
  }

  // Resolve the `<source>.<channel>` input form back to the human-readable
  // short-ID source segment for YAML emission. Bug #7's parser fix
  // canonicalises every `${nodes.<key>.<channel>}` reference to the
  // source node's uuid so the canvas can resolve edges by [id]; on save
  // we need to translate uuid back to [mapKey] so the YAML stays
  // round-trip identical (and REQ-PIPELINE-029-shaped — uuid references
  // in `${nodes.X.Y}` work but uuids in YAML dict keys do not).
  //
  // [rawInput] is the value stored on [EditorNode.input], typically
  // `<sourceId>.<channel>` after Bug #7's canonical rewrite. When
  // [uuidToMapKey] is null or has no entry for the source segment, the
  // ref is returned verbatim — power users hand-editing raw uuids still
  // round-trip without surprise.
  static String? _resolveInputForYaml(
    String? rawInput,
    Map<String, String>? uuidToMapKey,
  ) {
    if (rawInput == null) return null;
    if (uuidToMapKey == null || uuidToMapKey.isEmpty) return rawInput;
    final dotIndex = rawInput.indexOf('.');
    final source = dotIndex >= 0 ? rawInput.substring(0, dotIndex) : rawInput;
    final tail = dotIndex >= 0 ? rawInput.substring(dotIndex) : '';
    final mapKey = uuidToMapKey[source];
    if (mapKey == null || mapKey == source) return rawInput;
    return '$mapKey$tail';
  }

  Map<String, dynamic> toYamlMap({Map<String, String>? uuidToMapKey}) {
    final map = <String, dynamic>{'uuid': id};
    // REQ-BUG-022: a prefab instance that did not declare `type:` never gets
    // one written, since an instance `type:` overrides the prefab's own.
    if (typeDeclared || prefabRef == null) {
      map['type'] = removedType ?? _kindToYaml(type);
    }
    if (prefabRef != null) map['prefab'] = prefabRef;
    // REQ-UI-077: write `name:` only when the author wrote one. A name the
    // loader synthesised for a node that omitted `name:` stays omitted, so a
    // canonical pipeline round-trips unchanged.
    if (name != null && !nameIsSynthesized) map['name'] = name;
    if (label != null) map['label'] = label;
    if (group != null) map['group'] = group;
    if (contract != null) map['contract'] = contract;
    if (prompt != null) map['prompt'] = prompt;
    if (promptFile != null) map['prompt_file'] = promptFile;
    if (script != null) map['script'] = script;
    if (model != null) map['model'] = model;
    if (context != null) map['context'] = context;
    if (baseSession != null) map['base_session'] = baseSession;
    if (additionalContext != null) map['additional_context'] = additionalContext;
    final serializedInput = _resolveInputForYaml(input, uuidToMapKey);
    if (inputBlock != null) {
      final block = Map<String, dynamic>.from(inputBlock!);
      if (block.containsKey('input_id')) {
        // Legacy REQ-PIPELINE-018 HITL annotation shape: sync `from` field
        // from the editor's authoritative `input` ref.
        if (serializedInput != null) {
          block['from'] = serializedInput;
        } else {
          block.remove('from');
        }
      } else if (inputMapParam != null && serializedInput != null) {
        // Multi-entry REQ-PIPELINE-028 input_map: sync the primary param
        // (keyed by [inputMapParam]) to the current [input] ref so edits
        // made through the property panel are reflected. All other entries
        // are re-emitted verbatim from their stored mapKey expressions.
        final existing = block[inputMapParam!];
        if (existing is Map) {
          // REQ-EXTENSION-026 object-form value: sync only `from`, keeping
          // `when` (and any other sibling key) intact rather than
          // collapsing the whole param to a bare string. Wrapped through
          // [_wrapInputExpression] so a round-tripped `${pipeline.<name>}`
          // reference is emitted verbatim instead of double-wrapping into
          // the engine-invalid `${nodes.${pipeline.<name>}}`.
          final existingBlock = Map<String, dynamic>.from(existing);
          existingBlock['from'] = _withNodeReference(
            existing['from'],
            serializedInput,
          );
          block[inputMapParam!] = existingBlock;
        } else {
          block[inputMapParam!] = _withNodeReference(existing, serializedInput);
        }
      } else if (inputMapParam != null &&
          block.length == 1 &&
          block[inputMapParam!] is String) {
        // The user cleared the only input.
        block.clear();
      }
      if (block.isNotEmpty || inputBlock!.isEmpty) map['input'] = block;
    } else if (serializedInput != null) {
      // REQ-PIPELINE-028 input_map form (REQ-UI-023 AC-006 amendment): the
      // engine rejects the bare string form, so the saved YAML must always
      // be `{<param>: "${nodes.<id>.<channel>}"}` (or, for a Task 02
      // pipeline-scope round-trip, the already-wrapped `${pipeline.<name>}`
      // token verbatim -- see [_wrapInputExpression]). Reuse the param key
      // the node loaded with when available; nodes added via the editor (no
      // round-tripped param key) default to `upstream_output`, which matches
      // the canonical demo pipelines and gives downstream bodies a stable
      // `${input.upstream_output}` reference.
      //
      // Do NOT inject HITL `from` / `input_id` / `label` / `type` keys —
      // those would put the saved YAML between the HITL and input_map
      // oneOf branches and break server-side schema validation.
      final paramKey = inputMapParam ?? 'upstream_output';
      map['input'] = <String, dynamic>{
        paramKey: _wrapInputExpression(serializedInput),
      };
    }
    if (hitlBlock != null) map['hitl'] = hitlBlock;
    // Re-emit the merge `converge:` list, translating each entry's source
    // segment from the canonical uuid back to the author's short [mapKey] so
    // the saved YAML matches the REQ-PIPELINE-029 human-readable form (bug-006).
    if (converge != null) {
      map['converge'] = converge!
          .map((ref) => _resolveInputForYaml(ref, uuidToMapKey))
          .whereType<String>()
          .toList();
    }
    if (runLane != null) map['run_lane'] = runLane;
    if (maxConcurrentRuns != null) map['max_concurrent_runs'] = maxConcurrentRuns;
    if (onCapReached != null) map['on_cap_reached'] = onCapReached;
    if (condition != null) map['condition'] = condition;
    if (retry != null) {
      map['retry'] = <String, dynamic>{
        for (final key in retryKeys)
          if (retry!.containsKey(key)) key: retry![key],
      };
    }
    if (pipelineRef != null) map['pipeline'] = pipelineRef;
    if (pipelineInputs != null && pipelineInputs!.isNotEmpty) {
      map['inputs'] = pipelineInputs;
    }
    if (outputs != null) map['outputs'] = outputs!.toYamlMap();
    // REQ-PIPELINE-032: a typed output schema (no `mode:`) round-trips verbatim.
    // Mutually exclusive with [outputs] (the routing block) on the same node.
    if (typedOutputs != null) map['outputs'] = typedOutputs;
    // An explicit `interactive: false` is kept so a declared value survives the
    // editor round-trip; an absent key stays absent.
    if (interactive != null) map['interactive'] = interactive;
    // REQ-UI-042: emit the conditional-execution gate verbatim when present.
    if (when != null) map['when'] = when;
    // REQ-PIPELINE-086: emit the `when_false` sibling verbatim when present.
    if (whenFalse != null) map['when_false'] = whenFalse;
    // Fan-out spawn config: emit `dynamic: true` for a dynamic fan-out or an
    // `items:` sequence for a static one (mutually exclusive per
    // REQ-PIPELINE-017 AC-001). Policy is independent and emitted for both.
    // REQ-UI-024 replaced the former raw `fanOutRawConfig` passthrough with
    // these typed fields, so the raw map is no longer emitted here.
    if (type == DagNodeKind.fanOut) {
      if (isDynamic) {
        map['dynamic'] = true;
      } else if (items != null && items!.isNotEmpty) {
        map['items'] = items;
      }
    }
    if (fanOutPolicy != null) map['policy'] = fanOutPolicy;
    // REQ-BUG-005: omit-if-false, mirroring the `interactive` convention —
    // the schema default is false so an absent key is unambiguous.
    if (result == true) map['result'] = true;
    // REQ-BUG-005 AC-002: re-emit every unmodelled key verbatim. By
    // construction (see [_knownNodeKeys] in [fromYamlEntry]) [extraFields]
    // never contains a key already set above, so no collision is possible.
    final extra = extraFields;
    if (extra != null) {
      for (final entry in extra.entries) {
        map[entry.key] = entry.value;
      }
    }
    return map;
  }

  static String _kindToYaml(DagNodeKind kind) =>
      switch (kind) {
        DagNodeKind.start => 'start',
        DagNodeKind.watch => 'watch',
        DagNodeKind.agent => 'agent',
        DagNodeKind.script => 'script',
        DagNodeKind.agentRouter => 'agent_router',
        DagNodeKind.hitl => 'hitl',
        DagNodeKind.fanOut => 'fan-out',
        DagNodeKind.merge => 'merge',
        DagNodeKind.pipeline => 'pipeline',
        DagNodeKind.review => 'review',
      };
}

@immutable
class EditorEdge {
  const EditorEdge({
    required this.source,
    required this.target,
    this.outputChannel,
    this.isDefault = false,
  });

  final String source;
  final String target;
  // REQ-UI-023 AC-003: the source-node output channel this edge consumes,
  // derived from the target's input reference (`<source>.<channel>`). Null
  // for edges that fall back to the implicit `output` channel (which the
  // canvas renders without a label, matching the pre-REQ-UI-023 behaviour).
  final String? outputChannel;
  // REQ-UI-023 AC-003: true when [outputChannel] matches the source's
  // `outputs.default` field. Default edges render with a dashed stroke in the
  // same colour as standard edges to distinguish the fallback path without
  // introducing a new colour.
  final bool isDefault;
}

// In-memory pipeline state used by the editor controller.
@immutable
class EditorPipelineState {
  const EditorPipelineState({
    required this.pipelineId,
    required this.nodes,
    required this.edges,
    this.confidenceThreshold,
    this.schedule,
    this.autoStart = false,
    this.nextNodeIndex = 0,
    this.inputs,
    this.outputs,
    this.context,
    this.variables,
    this.groups,
    this.pack,
    this.userInvocable,
    this.bindingProfile,
    this.agentEnvironment,
    this.agentEnvironmentReason,
    this.mcpServers,
    this.instructionFiles,
    this.contextSources,
    this.layout,
  });

  final String pipelineId;
  final List<EditorNode> nodes;
  final List<EditorEdge> edges;
  final String? confidenceThreshold;
  final Map<String, dynamic>? schedule;
  // REQ-PIPELINE-015: when true, the server activates the pipeline immediately
  // after registration (and re-activates on server restart). Defaults to false.
  final bool autoStart;
  // Global counter: next node added to this pipeline gets index nextNodeIndex + 1.
  final int nextNodeIndex;
  // Pipeline-level external input declarations (REQ-PIPELINE-035), referenced
  // by nodes via `${pipeline.<input_id>}`. Each entry maps an input id to its
  // declaration map (`type`, `label`, `source`, optional `default`/`choices`).
  // The editor offers no authoring UX for this block in REQ-UI-023's scope; it
  // is round-tripped verbatim. Dropping it on save corrupts pipelines whose
  // node params reference `${pipeline.<id>}` — the engine then finds the refs
  // undeclared and FATALs at registration (bug-002). Null means no `inputs:`
  // block was declared in the YAML.
  final Map<String, dynamic>? inputs;
  // Pipeline-level `outputs:` block — the values this pipeline returns to its
  // caller when it is invoked as a subpipeline. Each entry maps an output name
  // to either a bare `${...}` binding expression or a `{type, value}` map. The
  // editor offers no authoring UX for the block; it is round-tripped verbatim.
  // Dropping it on save would break every parent that reads a declared return
  // as `${nodes.<invocation_id>.<key>}` — the engine rejects the undeclared
  // reference at registration. Null means no `outputs:` block was declared.
  final Map<String, dynamic>? outputs;
  // Pipeline-level `context:` block (REQ-UI-063) — declares which
  // InvocationContext fields (cwd, branch, worktree, repo_root) are relevant
  // to this pipeline's launch dialog. Each entry maps a field name to its
  // declared mode (currently always the string "relevant"). The editor
  // offers no authoring UX for the block; it is round-tripped verbatim.
  // Dropping it on save would both hide the field from the launch dialog and
  // undeclare any node param referencing `${pipeline.<field>}`, which the
  // engine then rejects at registration (mirroring the `inputs:`/`outputs:`
  // round-trip rationale above). Null means no `context:` block was declared.
  final Map<String, dynamic>? context;
  // Pipeline-scoped constants referenced via `${pipeline.<key>}` substitutions
  // (FB-010). The editor preserves the mapping verbatim through round-trip
  // without offering authoring UX in REQ-UI-023's scope. Null means no
  // `variables:` block was declared in the YAML.
  final Map<String, dynamic>? variables;
  // Pipeline-level `groups:` block (REQ-UI-131): the parents of the display
  // groups that nodes name in [EditorNode.group]. Maps a group name to
  // `{parent: <name>}`, an empty map or null. The editor offers no authoring
  // UX for it; it is round-tripped verbatim. Null means no block was declared.
  final Map<String, dynamic>? groups;
  // Pipeline-level provenance/runtime fields round-tripped verbatim (the
  // editor offers no authoring UX for them). Dropping these on save corrupts
  // pack pipelines: `pack` drives the UI provenance badge, `userInvocable`
  // gates launcher visibility, and `bindingProfile` selects the startup
  // binding (e.g. `mock` keeps reference pipelines runnable without a real
  // LLM — losing it falls the pipeline back to the `default` binding). Null
  // means the field was absent in the YAML.
  final String? pack;
  final bool? userInvocable;
  final String? bindingProfile;
  // Pipeline-level `agent_environment` (REQ-PIPELINE-083): `ambient` or
  // `isolated`. Isolated is the engine default when the field is absent
  // (REQ-PIPELINE-117). Round-tripped verbatim -- losing an `ambient`
  // declaration on save would silently isolate a pipeline that needs the
  // workspace's own skills and subagents. Null means the field was absent.
  final String? agentEnvironment;
  // Pipeline-level `agent_environment_reason` (REQ-PIPELINE-117): why an
  // ambient pipeline needs what isolation removes. Round-tripped verbatim --
  // dropping it on save would make the engine refuse the pipeline at startup.
  // Null means the field was absent.
  final String? agentEnvironmentReason;
  // Pipeline-level `mcp_servers` / `instruction_files` (REQ-PIPELINE-085):
  // what an isolated pipeline's nodes load back in. Round-tripped verbatim;
  // an empty list is a declaration of its own ("load none"), distinct from
  // null, which means the field was absent. Node-level overrides ride
  // [EditorNode.extraFields].
  final List<String>? mcpServers;
  final List<String>? instructionFiles;
  // Pipeline-level `context_sources` presets (REQ-PIPELINE-124), round-tripped
  // verbatim like [instructionFiles]: an empty list loads no project context,
  // null means the field was absent. Node-level values ride
  // [EditorNode.extraFields].
  final List<String>? contextSources;
  // Optional manual-layout block. Keyed by node UUID; each value is a map
  // with numeric `x` and `y` fields recording the node's pinned canvas
  // position (logical pixels from the canvas origin). Null means no nodes
  // are pinned and every node is positioned by the topological auto-layout.
  // When non-null and non-empty, nodes whose UUIDs appear in this map are
  // drawn at their pinned position; unlisted nodes fall through to
  // auto-layout. The block round-trips verbatim through YAML so a
  // hand-tuned layout survives a session close and reopen.
  final Map<String, dynamic>? layout;

  // Returns the pinned canvas offset for [nodeId], or null when the node is
  // not pinned. Coordinates are stored as num (double or int) in the YAML
  // map and coerced to double here so callers work with [Offset] directly.
  Offset? pinnedPositionFor(String nodeId) {
    final block = layout?[nodeId];
    if (block is! Map) return null;
    final x = block['x'];
    final y = block['y'];
    if (x is! num || y is! num) return null;
    return Offset(x.toDouble(), y.toDouble());
  }

  // Returns a typed map of all pinned positions (node UUID → canvas Offset),
  // or null when no nodes are pinned. Encapsulates the layout-map decoding
  // that was previously spread across call sites — callers no longer need to
  // iterate [layout.entries] and call [pinnedPositionFor] per node.
  Map<String, Offset>? get pinnedPositionsMap {
    final raw = layout;
    if (raw == null || raw.isEmpty) return null;
    final result = <String, Offset>{};
    for (final key in raw.keys) {
      final pos = pinnedPositionFor(key);
      if (pos != null) result[key] = pos;
    }
    return result.isEmpty ? null : result;
  }

  // Rebuilds the state with selected fields replaced. Preferred over the
  // manual `EditorPipelineState(...)` constructor pattern in the editor
  // controller — manual rebuilds historically forgot fields like
  // `autoStart` and `variables`, silently flipping them to their defaults
  // on every mutation. `copyWith` keeps the unspecified fields verbatim.
  EditorPipelineState copyWith({
    String? pipelineId,
    List<EditorNode>? nodes,
    List<EditorEdge>? edges,
    String? Function()? confidenceThreshold,
    Map<String, dynamic>? Function()? schedule,
    bool? autoStart,
    int? nextNodeIndex,
    Map<String, dynamic>? Function()? inputs,
    Map<String, dynamic>? Function()? outputs,
    Map<String, dynamic>? Function()? context,
    Map<String, dynamic>? Function()? variables,
    Map<String, dynamic>? Function()? groups,
    String? Function()? pack,
    bool? Function()? userInvocable,
    String? Function()? bindingProfile,
    String? Function()? agentEnvironment,
    String? Function()? agentEnvironmentReason,
    List<String>? Function()? mcpServers,
    List<String>? Function()? instructionFiles,
    List<String>? Function()? contextSources,
    Map<String, dynamic>? Function()? layout,
  }) {
    return EditorPipelineState(
      pipelineId: pipelineId ?? this.pipelineId,
      nodes: nodes ?? this.nodes,
      edges: edges ?? this.edges,
      confidenceThreshold: confidenceThreshold != null
          ? confidenceThreshold()
          : this.confidenceThreshold,
      schedule: schedule != null ? schedule() : this.schedule,
      autoStart: autoStart ?? this.autoStart,
      nextNodeIndex: nextNodeIndex ?? this.nextNodeIndex,
      inputs: inputs != null ? inputs() : this.inputs,
      outputs: outputs != null ? outputs() : this.outputs,
      context: context != null ? context() : this.context,
      variables: variables != null ? variables() : this.variables,
      groups: groups != null ? groups() : this.groups,
      pack: pack != null ? pack() : this.pack,
      userInvocable: userInvocable != null ? userInvocable() : this.userInvocable,
      bindingProfile:
          bindingProfile != null ? bindingProfile() : this.bindingProfile,
      agentEnvironment:
          agentEnvironment != null ? agentEnvironment() : this.agentEnvironment,
      agentEnvironmentReason: agentEnvironmentReason != null
          ? agentEnvironmentReason()
          : this.agentEnvironmentReason,
      mcpServers: mcpServers != null ? mcpServers() : this.mcpServers,
      instructionFiles:
          instructionFiles != null ? instructionFiles() : this.instructionFiles,
      contextSources:
          contextSources != null ? contextSources() : this.contextSources,
      layout: layout != null ? layout() : this.layout,
    );
  }
}
