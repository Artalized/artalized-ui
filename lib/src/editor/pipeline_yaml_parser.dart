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

import 'package:yaml/yaml.dart';

import '../models/dag_snapshot.dart';
import '../models/editor_pipeline.dart';

// Canonical UUID v4 pattern: 8-4-4-4-12 lowercase/uppercase hex with the
// version nibble `4` and the `8`/`9`/`a`/`b` variant nibble. Mirrors the shape
// produced by [generateNodeUuid]. A legacy YAML map key in this form carries
// no display value, so migration falls back to the synthetic default name for
// it rather than showing the raw UUID as the node label.
final _uuidV4Pattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

// Resolves the default name for a legacy node that lacked an explicit `name:`.
// Preserves the author-chosen YAML map key — the most meaningful identifier the
// original author wrote — as the node name when it is human-readable. Falls back
// to the synthetic `defaultNodeName` ("Type #N") only when the key is
// empty/whitespace-only or is itself a UUID v4 (neither carries display intent).
String _migratedDefaultName(String mapKey, DagNodeKind type, int positionIndex) {
  if (mapKey.trim().isEmpty || _uuidV4Pattern.hasMatch(mapKey)) {
    return defaultNodeName(type, positionIndex);
  }
  return mapKey;
}

// Result of parsing pipeline YAML into editor state.
// On success, [state] is non-null and [error] is null.
// On failure, [error] contains the parse error message.
// [migrated] is true when the input was in the legacy format (nodes lacked a
// `uuid` field); the controller uses this to trigger an auto-save.
class ParseResult {
  const ParseResult._({this.state, this.error, this.migrated = false});

  factory ParseResult.success(EditorPipelineState state, {bool migrated = false}) =>
      ParseResult._(state: state, migrated: migrated);
  factory ParseResult.failure(String error) => ParseResult._(error: error);

  final EditorPipelineState? state;
  final String? error;
  final bool migrated;

  bool get isSuccess => state != null;
}

// REQ-UI-033 AC-005: shared rejection text for the retired `type: hitl` node
// kind, collapsed into `script`/`agent` + `interactive: true` (REQ-PIPELINE-027).
// Exported so both the parser's hard registration-error rejection and the
// raw-YAML editor's advisory validator render the identical wording instead of
// hand-duplicating a string literal that can silently drift between the two
// surfaces. The wording also mirrors the engine's own registration error
// (pipeline/artalized_pipeline/engine.py).
String hitlRemovedMessage(String nodeKey) =>
    "node '$nodeKey': type: hitl was removed — use type: script + "
    'interactive: true (or type: agent + interactive: true)';

/// REQ-UI-139 AC-002: says what replaced the removed `script_with_context`
/// type. Shared by the property panel's notice and the YAML view's validation
/// banner, so both word it alike.
String scriptWithContextRemovedMessage(String nodeKey) =>
    "Node '$nodeKey': type: script_with_context was replaced by an agent "
    'node with a prompt file';

/// The message for a node that still declares the pre-rename router type
/// (artalized REQ-PIPELINE-132), which the platform refuses at startup.
String logicRenamedMessage(String nodeKey) =>
    "Node '$nodeKey': type: logic was renamed, use type: agent_router";

// Recursively converts a YAML node (YamlMap / YamlList from the `yaml`
// package, or a plain Map / List) into plain Dart collections so the value can
// be re-emitted by the serializer without depending on the immutable yaml
// wrapper types. Scalars are returned as-is. Used for pipeline-level blocks
// (`inputs:`) the editor preserves verbatim with no structural model.
dynamic _deepCopyYamlNode(dynamic node) {
  if (node is Map) {
    return <String, dynamic>{
      for (final entry in node.entries)
        entry.key.toString(): _deepCopyYamlNode(entry.value),
    };
  }
  if (node is List) {
    return [for (final item in node) _deepCopyYamlNode(item)];
  }
  return node;
}

// Deep-copies a YAML mapping into a plain `Map<String, dynamic>` with string
// keys and recursively-converted values.
Map<String, dynamic> _deepCopyYamlMap(Map node) =>
    _deepCopyYamlNode(node) as Map<String, dynamic>;

// [prefabTypes] maps a prefab node's YAML id to the engine type the server
// resolved for it (REQ-BUG-022); absent ids are shown as unresolved prefabs.
ParseResult parsePipelineYaml(
  String yamlContent, {
  Map<String, String> prefabTypes = const {},
}) {
  try {
    final doc = loadYaml(yamlContent);
    if (doc is! Map) {
      return ParseResult.failure('Expected a YAML map at root level');
    }
    final pipeline = doc['pipeline'];
    if (pipeline is! Map) {
      return ParseResult.failure('Missing required key: pipeline');
    }
    final pipelineId = pipeline['id'] as String? ?? '';
    final confidenceThreshold = pipeline['confidence_threshold'] as String?;
    // REQ-PIPELINE-015 AC-001 / AC-004: optional boolean, defaults to false
    // when absent so legacy YAML continues to load as manual-start.
    final autoStart = pipeline['auto_start'] is bool
        ? pipeline['auto_start'] as bool
        : false;
    final schedule = pipeline['schedule'] is Map
        ? Map<String, dynamic>.from(pipeline['schedule'] as Map)
        : null;
    // bug-002: preserve the pipeline-level `inputs:` block so external input
    // declarations (REQ-PIPELINE-035) referenced by node params via
    // `${pipeline.<input_id>}` survive the round-trip. The editor exposes no
    // authoring UX for it; the block is deep-copied and re-emitted verbatim.
    // Dropping it on save left node refs undeclared and the engine FATALed at
    // registration (the git-optimize run blocker).
    final inputs = pipeline['inputs'] is Map
        ? _deepCopyYamlMap(pipeline['inputs'] as Map)
        : null;
    // Preserve the pipeline-level `outputs:` block — the return contract this
    // pipeline exposes when invoked as a subpipeline. The editor exposes no
    // authoring UX for it; the block is deep-copied and re-emitted verbatim.
    // Dropping it on save leaves every parent that reads
    // `${nodes.<invocation_id>.<key>}` referencing an undeclared output, which
    // the engine rejects at registration.
    final outputs = pipeline['outputs'] is Map
        ? _deepCopyYamlMap(pipeline['outputs'] as Map)
        : null;
    // REQ-UI-063: preserve the pipeline-level `context:` block declaring which
    // InvocationContext fields (cwd, branch, worktree, repo_root) are relevant
    // to this pipeline's launch dialog. The editor exposes no authoring UX for
    // it; the block is deep-copied and re-emitted verbatim. Dropping it on
    // save both hides the field from the launch dialog and leaves any node
    // param referencing `${pipeline.<field>}` undeclared, which the engine
    // rejects at registration — the same failure mode bug-002 fixed for
    // `inputs:`.
    final context = pipeline['context'] is Map
        ? _deepCopyYamlMap(pipeline['context'] as Map)
        : null;
    // FB-010: preserve `variables:` so `${pipeline.<key>}` references in
    // node bodies survive the round-trip. The editor exposes no authoring
    // UX in REQ-UI-023's scope; the block is round-tripped verbatim.
    final variables = pipeline['variables'] is Map
        ? Map<String, dynamic>.from(pipeline['variables'] as Map)
        : null;
    // REQ-UI-131 AC-008: preserve the `groups:` block, which nests the display
    // groups the nodes name. Empty and null entries are declarations too.
    final groups = pipeline['groups'] is Map
        ? _deepCopyYamlMap(pipeline['groups'] as Map)
        : null;
    // Pipeline-level provenance/runtime fields preserved verbatim through the
    // round-trip (no authoring UX). Dropping them on save corrupts pack
    // pipelines — notably `binding_profile`, whose loss falls a reference
    // pipeline back from its `mock` binding to the real `default` one.
    final pack = pipeline['pack'] as String?;
    final userInvocable =
        pipeline['user_invocable'] is bool ? pipeline['user_invocable'] as bool : null;
    final bindingProfile = pipeline['binding_profile'] as String?;
    final agentEnvironment = pipeline['agent_environment'] as String?;
    final agentEnvironmentReason = pipeline['agent_environment_reason'] as String?;
    final mcpServers = _stringList(pipeline['mcp_servers']);
    final instructionFiles = _stringList(pipeline['instruction_files']);
    final contextSources = _stringList(pipeline['context_sources']);
    // Optional manual-layout block. Keyed by node UUID; values carry `x` and
    // `y` fields with the pinned canvas position. Absent when no nodes have
    // been manually repositioned. Decoded as a plain Map so coordinates
    // survive the YAML round-trip as numeric scalars.
    final rawLayout = pipeline['layout'];
    final layout = rawLayout is Map
        ? <String, dynamic>{
            for (final entry in rawLayout.entries)
              entry.key.toString(): entry.value is Map
                  ? Map<String, dynamic>.from(entry.value as Map)
                  : entry.value,
          }
        : null;
    final nodesMap = pipeline['nodes'];
    if (nodesMap is! Map) {
      return ParseResult.failure('Missing required key: pipeline.nodes');
    }

    // REQ-UI-033 AC-005: `type: hitl` was removed (REQ-PIPELINE-027) --
    // collapsed into `script`/`agent` + `interactive: true`. Reject the whole
    // pipeline up front, before any node is constructed, so the editor never
    // partially loads a pipeline that declares the retired kind.
    for (final entry in nodesMap.entries) {
      final nodeData = entry.value;
      if (nodeData is Map && nodeData['type'] == 'hitl') {
        return ParseResult.failure(hitlRemovedMessage(entry.key.toString()));
      }
    }

    // next_node_index persists the global node-addition counter across loads.
    final savedNextIndex = pipeline['next_node_index'] as int?;

    final nodes = <EditorNode>[];
    final edges = <EditorEdge>[];
    // REQ-UI-077: migration triggers only when a node lacks `uuid:` — the sole
    // genuinely legacy marker. `name:` is documented omit-if-default by the
    // pipeline schema, so its absence is the canonical shipped form, not a
    // legacy one; treating it as legacy rewrote every first-party pipeline the
    // moment a reader opened it. A display name is still defaulted below.
    bool needsMigration = false;
    int positionIndex = 0;

    // First pass: build a map-key → uuid lookup for EVERY node so input refs
    // resolve regardless of whether the author wrote them against the YAML
    // map key (e.g., `${nodes.main.output}`) or the uuid. Nodes that already
    // carry an explicit `uuid:` distinct from their map key are common in
    // hand-written demo pipelines; nodes that lack `uuid:` also get a fresh
    // UUID v4 here so migration can patch it back into the node body below.
    final mapKeyToUuid = <String, String>{};
    final mapKeysNeedingUuid = <String>{};
    for (final entry in nodesMap.entries) {
      final nodeId = entry.key as String;
      final nodeData =
          entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : <String, dynamic>{};
      final explicitUuid = nodeData['uuid'] as String?;
      if (explicitUuid != null) {
        mapKeyToUuid[nodeId] = explicitUuid;
      } else {
        mapKeyToUuid[nodeId] = generateNodeUuid();
        mapKeysNeedingUuid.add(nodeId);
      }
    }

    for (final entry in nodesMap.entries) {
      positionIndex++;
      final nodeId = entry.key as String;
      final nodeData =
          entry.value is Map ? Map<String, dynamic>.from(entry.value as Map) : <String, dynamic>{};
      if (!nodeData.containsKey('uuid')) {
        needsMigration = true;
      }
      // Patch generated UUID into nodeData for nodes that lacked one.
      final patchedData = mapKeysNeedingUuid.contains(nodeId)
          ? {...nodeData, 'uuid': mapKeyToUuid[nodeId]!}
          : nodeData;
      var node = EditorNode.fromYamlEntry(
        nodeId,
        patchedData,
        resolvedPrefabType: prefabTypes[nodeId],
      );
      // Assign a default name for any node that didn't have one in YAML. The
      // author's YAML map key is preserved as the name when it is human-
      // readable; the synthetic "Type #N" default is used only for empty/
      // whitespace-only or UUID-v4 keys.
      if (node.name == null) {
        node = node.copyWith(
          name: () => _migratedDefaultName(nodeId, node.type, positionIndex),
          // REQ-UI-077: for a canonical node (one that carries `uuid:`) the
          // default is display-only and is never written back, so opening the
          // file leaves it untouched. For a legacy node the default is part of
          // the migration that is persisted alongside the generated uuid, so
          // REQ-UI-025's saved output stays exactly as specified.
          nameIsSynthesized: !mapKeysNeedingUuid.contains(nodeId),
        );
      }
      // Always rewrite input refs from map key → uuid. Edges are looked up
      // by node.id (the uuid), so a hand-written ref like
      // `${nodes.main.output}` against a node whose uuid differs from its
      // map key would otherwise dangle — the canvas would draw nothing.
      if (node.input != null) {
        final parts = node.input!.split('.');
        final sourceKey = parts.first;
        final resolved = mapKeyToUuid[sourceKey];
        if (resolved != null && resolved != sourceKey) {
          final newInput = [resolved, ...parts.skip(1)].join('.');
          node = node.copyWith(input: () => newInput);
        }
      }
      // Merge `converge:` refs are also map-key → uuid canonicalised so the
      // converging edges resolve by node.id on the canvas, mirroring `input`.
      if (node.converge != null) {
        final canonical = node.converge!.map((ref) {
          final parts = ref.split('.');
          final resolved = mapKeyToUuid[parts.first];
          return (resolved != null && resolved != parts.first)
              ? [resolved, ...parts.skip(1)].join('.')
              : ref;
        }).toList();
        node = node.copyWith(converge: () => canonical);
      }
      nodes.add(node);
    }

    // Second pass: compute edges. Needs all nodes in scope so each edge can
    // look up the source's [ScriptOutputs] to determine [isDefault] (AC-003).
    final nodesById = {for (final n in nodes) n.id: n};
    for (final node in nodes) {
      // A merge node converges multiple upstream branches; draw one edge per
      // `converge:` ref so the canvas renders the convergence (the engine
      // treats each entry as an upstream reference, like `input`).
      if (node.converge != null) {
        for (final ref in node.converge!) {
          edges.add(_edgeFromRef(ref, node.id, nodesById));
        }
        continue;
      }
      if (node.input == null) continue;
      edges.add(_edgeFromRef(node.input!, node.id, nodesById));
    }

    final nextNodeIndex = savedNextIndex ?? positionIndex;

    return ParseResult.success(
      EditorPipelineState(
        pipelineId: pipelineId,
        nodes: nodes,
        edges: edges,
        confidenceThreshold: confidenceThreshold,
        schedule: schedule,
        autoStart: autoStart,
        nextNodeIndex: nextNodeIndex,
        inputs: inputs,
        outputs: outputs,
        context: context,
        variables: variables,
        groups: groups,
        pack: pack,
        userInvocable: userInvocable,
        bindingProfile: bindingProfile,
        agentEnvironment: agentEnvironment,
        agentEnvironmentReason: agentEnvironmentReason,
        mcpServers: mcpServers,
        instructionFiles: instructionFiles,
        contextSources: contextSources,
        layout: layout,
      ),
      migrated: needsMigration,
    );
  } catch (e) {
    return ParseResult.failure('YAML parse error: $e');
  }
}

// Build a canvas edge from a canonical `<sourceId>.<channel>` upstream
// reference into [targetId]. Shared by the `input` and merge `converge:`
// edge passes so both resolve the source's [ScriptOutputs] identically for
// the implicit-`output` and default-channel cases (AC-003).
EditorEdge _edgeFromRef(
  String ref,
  String targetId,
  Map<String, EditorNode> nodesById,
) {
  final parts = ref.split('.');
  final sourceId = parts.first;
  final channel = parts.length > 1 ? parts.skip(1).join('.') : null;
  final sourceNode = nodesById[sourceId];
  // The implicit `output` channel — used by nodes that do not declare an
  // `outputs` block — has no label so it falls through as null.
  final outputChannel =
      channel == 'output' && sourceNode?.outputs == null ? null : channel;
  final isDefault = sourceNode?.outputs?.defaultName != null &&
      channel == sourceNode!.outputs!.defaultName;
  return EditorEdge(
    source: sourceId,
    target: targetId,
    outputChannel: outputChannel,
    isDefault: isDefault,
  );
}

// Reads a YAML sequence of scalars as strings; null when [value] is not a list.
List<String>? _stringList(Object? value) {
  if (value is! List) return null;
  return [for (final item in value) item.toString()];
}

String serializePipelineYaml(EditorPipelineState state) {
  final buffer = StringBuffer();
  buffer.writeln('pipeline:');
  buffer.writeln('  id: ${state.pipelineId}');
  // Round-trip pipeline-level provenance/runtime fields verbatim. Emitting
  // them right after `id` matches the pack source layout. Omit-if-absent so
  // pipelines that never declared them stay minimal.
  if (state.pack != null) {
    buffer.writeln('  pack: ${_yamlValue(state.pack)}');
  }
  if (state.userInvocable != null) {
    buffer.writeln('  user_invocable: ${state.userInvocable}');
  }
  if (state.bindingProfile != null) {
    buffer.writeln('  binding_profile: ${_yamlValue(state.bindingProfile)}');
  }
  if (state.agentEnvironment != null) {
    buffer.writeln('  agent_environment: ${_yamlValue(state.agentEnvironment)}');
  }
  if (state.agentEnvironmentReason != null) {
    buffer.writeln(
        '  agent_environment_reason: ${_yamlValue(state.agentEnvironmentReason)}');
  }
  final mcpServers = state.mcpServers;
  if (mcpServers != null) {
    _writeListBlock(buffer, 'mcp_servers', mcpServers, 2);
  }
  final instructionFiles = state.instructionFiles;
  if (instructionFiles != null) {
    _writeListBlock(buffer, 'instruction_files', instructionFiles, 2);
  }
  final contextSources = state.contextSources;
  if (contextSources != null) {
    _writeListBlock(buffer, 'context_sources', contextSources, 2);
  }
  buffer.writeln('  next_node_index: ${state.nextNodeIndex}');
  if (state.confidenceThreshold != null) {
    buffer.writeln('  confidence_threshold: ${state.confidenceThreshold}');
  }
  // Omit-if-default: only emit auto_start when it's true. The schema default
  // is false, so absence is unambiguous and keeps the manual-start common
  // case YAML minimal.
  if (state.autoStart) {
    buffer.writeln('  auto_start: true');
  }
  if (state.schedule != null) {
    buffer.writeln('  schedule:');
    for (final entry in state.schedule!.entries) {
      buffer.writeln('    ${entry.key}: ${_yamlValue(entry.value)}');
    }
  }
  // bug-002: round-trip the pipeline-level `inputs:` block verbatim. The
  // engine resolves `${pipeline.<input_id>}` node-param references against
  // these declarations at registration; dropping the block on save left the
  // refs undeclared and the engine FATALed at run start (the git-optimize run
  // blocker). Emitted via the shared nested-map writer so multi-level entries
  // (e.g. a `choice` input's `choices:` list) survive the round-trip.
  final inputs = state.inputs;
  if (inputs != null && inputs.isNotEmpty) {
    _writeMapBlock(buffer, 'inputs', inputs, 2);
  }
  // Round-trip the pipeline-level `outputs:` return contract verbatim, for the
  // same reason as `inputs:` above — the engine validates every parent-side
  // `${nodes.<invocation_id>.<key>}` read against this block at registration.
  final outputs = state.outputs;
  if (outputs != null && outputs.isNotEmpty) {
    _writeMapBlock(buffer, 'outputs', outputs, 2);
  }
  // REQ-UI-063: round-trip the pipeline-level `context:` block verbatim, for
  // the same reason as `inputs:`/`outputs:` above.
  final context = state.context;
  if (context != null && context.isNotEmpty) {
    _writeMapBlock(buffer, 'context', context, 2);
  }
  // FB-010: round-trip pipeline-scoped variables. The engine resolves
  // `${pipeline.<key>}` references against this block on registration;
  // dropping it on save corrupts the saved YAML when a node body uses
  // such a substitution (e.g. demo `decide.additional_context`).
  final variables = state.variables;
  if (variables != null && variables.isNotEmpty) {
    buffer.writeln('  variables:');
    for (final entry in variables.entries) {
      buffer.writeln('    ${entry.key}: ${_yamlValue(entry.value)}');
    }
  }
  final groups = state.groups;
  if (groups != null) {
    _writeMapBlock(buffer, 'groups', groups, 2);
  }
  // Omit-if-empty: only emit the layout block when at least one node is
  // pinned. Keyed by node UUID; values carry `x` and `y` as plain numbers
  // so the coordinates survive a YAML round-trip without quoting.
  final layoutBlock = state.layout;
  if (layoutBlock != null && layoutBlock.isNotEmpty) {
    buffer.writeln('  layout:');
    for (final entry in layoutBlock.entries) {
      final pos = entry.value;
      if (pos is Map) {
        final x = pos['x'];
        final y = pos['y'];
        if (x is num && y is num) {
          buffer.writeln('    ${entry.key}:');
          buffer.writeln('      x: $x');
          buffer.writeln('      y: $y');
        }
      }
    }
  }
  buffer.writeln('');
  buffer.writeln('  nodes:');
  // REQ-PIPELINE-029: the YAML dict key must be an author-chosen short ID
  // matching `^[a-z][a-z0-9_]*$`. Emit [EditorNode.mapKey] (not [id]) so
  // hand-written demos that loaded with explicit `uuid:` sidecars round-
  // trip without flipping every node key to its uuid (FB-008). Also
  // build the uuid → mapKey lookup once so each node's input refs can be
  // translated back to the human-readable `${nodes.<mapKey>.<channel>}`
  // form on save.
  final uuidToMapKey = <String, String>{
    for (final node in state.nodes) node.id: node.mapKey,
  };
  for (final node in state.nodes) {
    buffer.writeln('    ${node.mapKey}:');
    final props = node.toYamlMap(uuidToMapKey: uuidToMapKey);
    for (final entry in props.entries) {
      if (entry.value is Map) {
        _writeMapBlock(buffer, entry.key, entry.value as Map, 6);
      } else if (entry.value is List) {
        _writeListBlock(buffer, entry.key, entry.value as List, 6);
      } else {
        _writeScalarOrBlock(buffer, 6, entry.key, entry.value);
      }
    }
  }
  return buffer.toString();
}

// Recursively emits a YAML mapping block at the given indent level. Used for
// the `outputs` block (which carries a nested `map:` sub-mapping) and any
// other nested-Map node properties so YAML round-trips cleanly without
// falling back to flow-style `{key: value}` syntax. An empty map is written as
// `key: {}`: a bare `key:` reads back as null.
void _writeMapBlock(
  StringBuffer buffer,
  String key,
  Map block,
  int indent,
) {
  final indentStr = ' ' * indent;
  if (block.isEmpty) {
    buffer.writeln('$indentStr$key: {}');
    return;
  }
  buffer.writeln('$indentStr$key:');
  for (final entry in block.entries) {
    final subKey = _yamlKey(entry.key as String);
    final value = entry.value;
    if (value is List) {
      _writeListBlock(buffer, subKey, value, indent + 2);
    } else if (value is Map) {
      _writeMapBlock(buffer, subKey, value, indent + 2);
    } else {
      _writeScalarOrBlock(buffer, indent + 2, subKey, value);
    }
  }
}

// Emits a YAML block sequence (`key:` followed by `- item` lines) at the given
// indent. Used for top-level list node properties (fan-out `items:`, merge
// `converge:`) so they round-trip as block sequences matching the pack source
// layout instead of collapsing to a flow `[a, b]` scalar. An empty list is
// written as `key: []`: a bare `key:` reads back as null, which drops an
// explicit "none" declaration (REQ-PIPELINE-085 `mcp_servers: []`) and fails
// schema validation as "None is not of type 'array'".
void _writeListBlock(
  StringBuffer buffer,
  String key,
  List items,
  int indent,
) {
  final indentStr = ' ' * indent;
  if (items.isEmpty) {
    buffer.writeln('$indentStr$key: []');
    return;
  }
  buffer.writeln('$indentStr$key:');
  for (final item in items) {
    buffer.writeln('$indentStr  - ${_yamlValue(item)}');
  }
}

// Emits `key: value` at [indent] spaces. Multi-line strings are written as a
// YAML literal block scalar so embedded newlines survive the round-trip. A
// single-quoted scalar (the `_yamlValue` fallback) folds newlines into spaces,
// which silently collapses multi-line `script:` blocks onto one line and breaks
// them under `/bin/sh` (REQ-PIPELINE-027 demo feedback Bug #1).
//
// The block chomping indicator is chosen from the source value's trailing
// newlines so the parsed-back value equals the authored value verbatim:
//   - strip (`|-`) when the value has no trailing newline — otherwise clip
//     would re-add one, giving a value that does NOT round-trip.
//   - clip  (`|`)  when the value ends in exactly one trailing newline.
//   - keep  (`|+`) when the value ends in two or more trailing newlines, so
//     every authored trailing newline survives.
void _writeScalarOrBlock(
  StringBuffer buffer,
  int indent,
  String key,
  dynamic value,
) {
  final indentStr = ' ' * indent;
  if (value is String && value.contains('\n')) {
    var trailingNewlines = 0;
    for (var i = value.length - 1; i >= 0 && value[i] == '\n'; i--) {
      trailingNewlines++;
    }
    final String indicator;
    if (trailingNewlines == 0) {
      indicator = '|-';
    } else if (trailingNewlines == 1) {
      indicator = '|';
    } else {
      indicator = '|+';
    }
    buffer.writeln('$indentStr$key: $indicator');

    // `split('\n')` yields one trailing empty segment per trailing newline. The
    // chomping indicator restores newlines on parse: strip/clip re-add none/one,
    // so drop every trailing empty segment; keep re-adds one final line break and
    // then restores every emitted trailing blank line, so k trailing newlines
    // must emit k-1 trailing blank lines — drop exactly one trailing empty
    // segment regardless of k (dropping `trailingNewlines - 1` would emit only a
    // single trailing blank line and collapse any k>=3 down to 2 on parse-back).
    final lines = value.split('\n');
    var emitCount = lines.length;
    final droppableTrailingBlanks = indicator == '|+' ? 1 : trailingNewlines;
    var dropped = 0;
    while (dropped < droppableTrailingBlanks &&
        emitCount > 0 &&
        lines[emitCount - 1].isEmpty) {
      emitCount--;
      dropped++;
    }

    final contentIndent = ' ' * (indent + 2);
    for (var i = 0; i < emitCount; i++) {
      final line = lines[i];
      // Blank interior lines must stay blank (no trailing indent whitespace).
      buffer.writeln(line.isEmpty ? '' : '$contentIndent$line');
    }
    return;
  }
  buffer.writeln('$indentStr$key: ${_yamlValue(value)}');
}

// REQ-UI-023 feedback Bug #6 / bug-010: YAML scalars (both mapping keys AND
// plain values) that look like numbers, booleans, or the null sentinel must
// be quoted so the engine's YAML loader does NOT re-type them.
// `runner._match_return_code` iterates `outputs.map` entries and skips any
// non-string key (`if isinstance(key, str) and key not in
// ('success', 'failure')`), so an unquoted `0:` in the YAML becomes `int 0`
// in Python and the integer-literal match-pass never fires (Bug #6, keys).
//
// bug-010: the same hazard applies to plain scalar VALUES. Dart's
// `package:yaml` parser (YAML 1.2 core schema) resolves only `true`/`false`
// as booleans, so a value like `choices: [Yes, No]` round-trips fine through
// the editor's own parse/serialize cycle and looks correct in every
// client-side check. But the server validates the saved YAML with PyYAML,
// which follows the YAML 1.1 resolver and treats `yes`/`no`/`on`/`off`
// (case-insensitively) as booleans too — so the unquoted `No` silently
// became Python `False`, tripping the JSON-schema `type: string` check on
// `pipeline.inputs.approval_gate.choices[1]` and rejecting the save with
// "False is not of type 'string'" for a save that touched an unrelated node
// entirely. [_needsYamlQuoting] is shared by [_yamlKey] and [_yamlValue] so
// both surfaces stay in lockstep as new reserved tokens are discovered.
//
// bug-012: the same client/server resolver mismatch applies to ISO-8601
// date/timestamp-like scalars. Dart's `package:yaml` parses `2024-01-01` and
// `2024-01-01T10:00:00` as plain Strings, but PyYAML's YAML 1.1 resolver
// retypes them to `datetime.date`/`datetime.datetime`, tripping the same
// `type: string` schema check. The number regex is also broadened here to
// PyYAML's int forms (leading `+`, underscore-grouped digits like `1_000`).
const _reservedYamlScalars = {
  'true', 'false', 'yes', 'no', 'on', 'off', 'null', '~',
};

bool _looksLikeYamlNumber(String value) =>
    RegExp(r'^[-+]?\d[\d_]*(\.[\d_]+)?$').hasMatch(value);

// Matches the YYYY-MM-DD date and YYYY-MM-DD[Tt ]HH:MM:SS timestamp forms
// PyYAML's implicit timestamp resolver retypes; the trailing time/timezone
// groups are optional so a bare date is caught too.
final _yamlTimestampPattern = RegExp(
  r'^\d{4}-\d\d?-\d\d?'
  r'(?:[Tt ]+\d\d?:\d\d:\d\d(?:\.\d*)?'
  r'(?:[ \t]*(?:Z|[-+]\d\d?(?::?\d\d)?))?)?$',
);

bool _looksLikeYamlTimestamp(String value) =>
    _yamlTimestampPattern.hasMatch(value);

const _yamlIndicatorLeaders = '{}[],&*!|>%@`';

// Returns true when [value] must be single-quoted to survive a round-trip
// through a YAML 1.1 parser as the plain string it is. Empty strings are
// included: a bare `key:` re-parses to null, silently turning an
// empty-string value (e.g. an input's `default: ""`) into a missing one
// (bug-002).
bool _needsYamlQuoting(String value) {
  if (value.isEmpty) return true;
  if (_looksLikeYamlNumber(value)) return true;
  if (_looksLikeYamlTimestamp(value)) return true;
  if (_reservedYamlScalars.contains(value.toLowerCase())) return true;
  // A leading YAML indicator (flow collection, anchor/alias, tag, block
  // scalar, directive, reserved) makes a plain scalar unparseable, e.g. an
  // `invoke.args` entry `{files[*]}` read back as a flow mapping.
  if (_yamlIndicatorLeaders.contains(value[0])) return true;
  // `- ` and `? ` open a sequence item and a mapping key, and a plain scalar
  // loses its surrounding whitespace.
  if (RegExp(r'^[-?](\s|$)').hasMatch(value)) return true;
  if (value != value.trim()) return true;
  return value.contains(':') ||
      value.contains('#') ||
      value.contains("'") ||
      value.contains('"') ||
      value.contains('\n');
}

String _quoteYamlScalar(String value) => "'${value.replaceAll("'", "''")}'";

String _yamlKey(String key) =>
    _needsYamlQuoting(key) ? _quoteYamlScalar(key) : key;

String _yamlValue(dynamic value) {
  if (value is String) {
    return _needsYamlQuoting(value) ? _quoteYamlScalar(value) : value;
  }
  return value.toString();
}
