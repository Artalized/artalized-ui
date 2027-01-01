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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:artalized_ui/src/models/dag_snapshot.dart';
import 'package:artalized_ui/src/models/editor_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'support/platform_corpus.dart';

// New canonical format: nodes carry uuid and name fields.
const _validYaml = '''
pipeline:
  id: test-pipeline
  next_node_index: 5

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #2'
      type: agent
      contract: build
      input: start.output
    validate:
      uuid: validate
      name: 'Script #3'
      type: script
      script: validate.py
    gate:
      uuid: gate
      name: 'Agent router #4'
      type: agent_router
    deploy:
      uuid: deploy
      name: 'Agent #5'
      type: agent
      contract: deploy
      input: gate.output
''';

// Legacy format (no uuid fields) — used for migration tests.
const _legacyYaml = '''
pipeline:
  id: test-pipeline

  nodes:
    start:
      type: start
      run_lane: main
    build:
      type: agent
      contract: build
      input: start.output
''';

// New format with a custom name distinct from uuid.
const _namedNodeYaml = '''
pipeline:
  id: test-pipeline

  nodes:
    abc-uuid-001:
      uuid: abc-uuid-001
      name: My Start Node
      type: start
      run_lane: main
    def-uuid-002:
      uuid: def-uuid-002
      type: agent
      contract: build
      input: abc-uuid-001.output
''';

void main() {
  group('parsePipelineYaml', () {
    test('parses valid YAML into an EditorPipelineState', () {
      final result = parsePipelineYaml(_validYaml);

      expect(result.isSuccess, isTrue);
      expect(result.state, isNotNull);
      expect(result.state!.nodes.length, 5);
    });

    test('maps node types correctly', () {
      final result = parsePipelineYaml(_validYaml);
      final nodes = {for (final n in result.state!.nodes) n.id: n};

      expect(nodes['start']!.type, DagNodeKind.start);
      expect(nodes['build']!.type, DagNodeKind.agent);
      expect(nodes['validate']!.type, DagNodeKind.script);
      expect(nodes['gate']!.type, DagNodeKind.agentRouter);
      expect(nodes['deploy']!.type, DagNodeKind.agent);
    });

    test('preserves type-specific properties', () {
      final result = parsePipelineYaml(_validYaml);
      final nodes = {for (final n in result.state!.nodes) n.id: n};

      expect(nodes['start']!.runLane, 'main');
      expect(nodes['build']!.contract, 'build');
      expect(nodes['validate']!.script, 'validate.py');
      expect(nodes['gate']!.type, DagNodeKind.agentRouter);
    });

    test('detects edges from input references', () {
      final result = parsePipelineYaml(_validYaml);

      expect(result.state!.edges, isNotEmpty);
      expect(
        result.state!.edges.any((e) => e.source == 'start' && e.target == 'build'),
        isTrue,
      );
      expect(
        result.state!.edges.any((e) => e.source == 'gate' && e.target == 'deploy'),
        isTrue,
      );
    });

    test('returns error for empty input', () {
      final result = parsePipelineYaml('');
      expect(result.isSuccess, isFalse);
      expect(result.error, isNotNull);
    });

    test('returns error for invalid YAML syntax', () {
      final result = parsePipelineYaml('not: [valid yaml');
      expect(result.isSuccess, isFalse);
    });

    // TC-001: pipeline schema accepts uuid and name fields.
    test('TC-001: reads uuid field into node id', () {
      final result = parsePipelineYaml(_namedNodeYaml);

      expect(result.isSuccess, isTrue);
      final nodes = {for (final n in result.state!.nodes) n.id: n};
      expect(nodes.containsKey('abc-uuid-001'), isTrue);
      expect(nodes.containsKey('def-uuid-002'), isTrue);
    });

    test('TC-001: reads name field and exposes it via displayName', () {
      final result = parsePipelineYaml(_namedNodeYaml);

      expect(result.isSuccess, isTrue);
      final named = result.state!.nodes.firstWhere((n) => n.id == 'abc-uuid-001');
      expect(named.name, 'My Start Node');
      expect(named.displayName, 'My Start Node');
    });

    test('TC-001: node without name inherits its YAML map key as display name', () {
      // _namedNodeYaml has def-uuid-002 without a name field; the loader
      // preserves the human-readable YAML map key as the name rather than
      // assigning the synthetic "Type #N" default (REQ-UI-025 AC-001).
      // REQ-UI-077: the node carries `uuid:`, so it is canonical — the
      // defaulted name is display-only and the pipeline is NOT migrated.
      final result = parsePipelineYaml(_namedNodeYaml);

      expect(result.isSuccess, isTrue);
      expect(result.migrated, isFalse);
      final unnamed = result.state!.nodes.firstWhere((n) => n.id == 'def-uuid-002');
      expect(unnamed.name, 'def-uuid-002');
      expect(unnamed.displayName, 'def-uuid-002');
    });

    // TC-002: backward-compatibility migration.
    test('TC-002: legacy pipeline (no uuid) sets migrated=true', () {
      final result = parsePipelineYaml(_legacyYaml);

      expect(result.isSuccess, isTrue);
      expect(result.migrated, isTrue);
    });

    test('TC-002: migrated nodes receive UUID v4 ids (not YAML map keys)', () {
      final result = parsePipelineYaml(_legacyYaml);

      expect(result.isSuccess, isTrue);
      final uuidV4 = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      for (final node in result.state!.nodes) {
        expect(node.id, matches(uuidV4),
            reason: 'Migrated node id should be UUID v4, not the original map key');
      }
    });

    test('TC-002: migrated nodes inherit their YAML map keys as names', () {
      final result = parsePipelineYaml(_legacyYaml);

      expect(result.isSuccess, isTrue);
      final nodes = result.state!.nodes;
      // Human-readable map keys `start` and `build` are preserved as names
      // instead of the synthetic "Start #1"/"Agent #2" defaults
      // (REQ-UI-025 AC-001).
      expect(nodes[0].name, 'start');
      expect(nodes[1].name, 'build');
    });

    test('TC-002: migrated edge references resolve correctly', () {
      final result = parsePipelineYaml(_legacyYaml);

      expect(result.isSuccess, isTrue);
      final nodes = result.state!.nodes;
      // Edge source/target use the new UUID ids, not the original YAML map keys.
      expect(
        result.state!.edges.any((e) => e.source == nodes[0].id && e.target == nodes[1].id),
        isTrue,
      );
    });

    test('new-format pipeline has migrated=false', () {
      final result = parsePipelineYaml(_validYaml);

      expect(result.isSuccess, isTrue);
      expect(result.migrated, isFalse);
    });

    // Vocabulary rename back-compat: the agent reference field was renamed
    // `skill` → `contract`. The parser still accepts the retired `skill:`
    // key as a legacy alias, surfacing it through `node.contract`.
    test('legacy `skill:` key parses into node.contract', () {
      const yaml = '''
pipeline:
  id: legacy-skill

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
    build:
      uuid: build
      name: 'Agent #2'
      type: agent
      skill: foo
      input: start.output
''';
      final result = parsePipelineYaml(yaml);

      expect(result.isSuccess, isTrue, reason: result.error);
      final build = result.state!.nodes.firstWhere((n) => n.id == 'build');
      expect(build.contract, 'foo',
          reason: 'retired `skill:` alias must populate node.contract');
    });

    // Pipeline-level provenance/runtime fields (`pack`, `user_invocable`,
    // `binding_profile`) must round-trip. A prior bug dropped them on save,
    // corrupting pack pipelines — losing `binding_profile: mock` fell a
    // reference pipeline back to its real `default` binding and broke startup.
    test('round-trips pack / user_invocable / binding_profile', () {
      const yaml = '''
pipeline:
  id: example-workflow
  pack: artalized/reference
  user_invocable: true
  binding_profile: mock

  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    analyse:
      uuid: analyse
      name: 'Agent #2'
      type: agent
      contract: example-analyse
      input: begin.output
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final state = parsed.state!;
      expect(state.pack, 'artalized/reference');
      expect(state.userInvocable, isTrue);
      expect(state.bindingProfile, 'mock');

      final out = serializePipelineYaml(state);
      expect(out, contains('pack: artalized/reference'));
      expect(out, contains('user_invocable: true'));
      expect(out, contains('binding_profile: mock'));
      expect(out, contains('contract: example-analyse'));
    });

    // REQ-PIPELINE-083: the session-control fields must survive a save. A lost
    // `agent_environment` silently puts an isolated pipeline back on the
    // workspace's own instruction files and MCP servers; a lost `context: fork`
    // or `tools:` changes what every run of the node costs and can do.
    test('round-trips agent_environment, context: fork and tools', () {
      const yaml = '''
pipeline:
  id: forking-review
  agent_environment: isolated

  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    prepare:
      uuid: prepare
      name: 'Agent #2'
      type: agent
      contract: example-prepare
      input: begin.output
    review:
      uuid: review
      name: 'Agent #3'
      type: agent
      contract: example-review
      context: fork
      base_session: prepare
      tools:
        - Bash
        - Read
      input: prepare.output
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final state = parsed.state!;
      expect(state.agentEnvironment, 'isolated');
      final review = state.nodes.firstWhere((node) => node.id == 'review');
      expect(review.context, 'fork');
      expect(review.baseSession, 'prepare');

      final reparsed = parsePipelineYaml(serializePipelineYaml(state));
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final roundTripped = reparsed.state!;
      expect(roundTripped.agentEnvironment, 'isolated');
      final reviewAgain = roundTripped.nodes.firstWhere((node) => node.id == 'review');
      expect(reviewAgain.context, 'fork');
      expect(reviewAgain.baseSession, 'prepare');
      expect(reviewAgain.extraFields?['tools'], ['Bash', 'Read']);
    });

    // REQ-PIPELINE-117: an ambient pipeline's stated reason must survive a
    // save, or the engine refuses the saved pipeline at startup.
    test('round-trips agent_environment: ambient with its reason', () {
      const yaml = '''
pipeline:
  id: ambient-demo
  agent_environment: ambient
  agent_environment_reason: Dispatches a project subagent that isolation removes
  nodes:
    step:
      name: 'Agent #1'
      type: agent
      contract: example-review
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      expect(parsed.state!.agentEnvironment, 'ambient');
      expect(
        parsed.state!.agentEnvironmentReason,
        'Dispatches a project subagent that isolation removes',
      );

      final reparsed = parsePipelineYaml(serializePipelineYaml(parsed.state!));
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      expect(reparsed.state!.agentEnvironment, 'ambient');
      expect(
        reparsed.state!.agentEnvironmentReason,
        'Dispatches a project subagent that isolation removes',
      );
    });

    // REQ-PIPELINE-085: the declared `mcp_servers`/`instruction_files` must
    // survive a save at pipeline and node level. An empty list is a real
    // declaration ("load none"); written as a bare `key:` it became YAML null
    // and the server refused the copy with "None is not of type 'array'".
    test('round-trips mcp_servers and instruction_files, empty lists included', () {
      const yaml = '''
pipeline:
  id: isolated-context
  agent_environment: isolated
  mcp_servers:
    - atlassian
  instruction_files:
    - CLAUDE.md
    - .claude/rules/*.md

  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    review:
      uuid: review
      name: 'Agent #2'
      type: agent
      contract: example-review
      input: begin.output
      mcp_servers: []
      instruction_files:
        - AGENTS.md
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final serialized = serializePipelineYaml(parsed.state!);
      final pipeline = (loadYaml(serialized) as YamlMap)['pipeline'] as YamlMap;
      expect(pipeline['mcp_servers'], ['atlassian']);
      expect(pipeline['instruction_files'], ['CLAUDE.md', '.claude/rules/*.md']);
      final review = (pipeline['nodes'] as YamlMap)['review'] as YamlMap;
      expect(review['mcp_servers'], isA<List>());
      expect(review['mcp_servers'], isEmpty);
      expect(review['instruction_files'], ['AGENTS.md']);

      final reparsed = parsePipelineYaml(serialized);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      expect(serializePipelineYaml(reparsed.state!), serialized);
    });

    // REQ-PIPELINE-085: the shipped reference pipeline is what "Copy to
    // workspace" serializes; its `override` node's `mcp_servers: []` must reach
    // the server as an empty list, never null.
    test('the example-isolated-context reference pipeline survives a save',
        skip: platformCorpusSkip, () {
      final source = File(
              platformCorpusPath('packs/reference/pipelines/example-isolated-context.yaml'))
          .readAsStringSync();
      final parsed = parsePipelineYaml(source);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final serialized = serializePipelineYaml(parsed.state!);
      final pipeline = (loadYaml(serialized) as YamlMap)['pipeline'] as YamlMap;
      final original = (loadYaml(source) as YamlMap)['pipeline'] as YamlMap;
      expect(pipeline['mcp_servers'], original['mcp_servers']);
      expect(pipeline['instruction_files'], original['instruction_files']);
      final nodes = pipeline['nodes'] as YamlMap;
      final originalNodes = original['nodes'] as YamlMap;
      for (final key in ['mcp_servers', 'instruction_files']) {
        expect((nodes['override'] as YamlMap)[key],
            (originalNodes['override'] as YamlMap)[key]);
        expect((nodes['step'] as YamlMap).containsKey(key), isFalse);
      }
    });

    // REQ-PIPELINE-124: the pipeline-level `context_sources` presets and the
    // node-level ones (empty list included, which loads no project context) must
    // survive a save; a bare `context_sources:` would become YAML null.
    test('round-trips context_sources at pipeline and node level, empty lists included', () {
      const yaml = '''
pipeline:
  id: context-presets
  agent_environment: isolated
  context_sources:
    - project_memory
    - local_memory

  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    review:
      uuid: review
      name: 'Agent #2'
      type: agent
      contract: example-review
      input: begin.output
      context_sources:
        - rules
    bare:
      uuid: bare
      name: 'Agent #3'
      type: agent
      contract: example-review
      input: review.output
      context_sources: []
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      expect(parsed.state!.contextSources, ['project_memory', 'local_memory']);

      final serialized = serializePipelineYaml(parsed.state!);
      final pipeline = (loadYaml(serialized) as YamlMap)['pipeline'] as YamlMap;
      expect(pipeline['context_sources'], ['project_memory', 'local_memory']);
      final nodes = pipeline['nodes'] as YamlMap;
      expect((nodes['review'] as YamlMap)['context_sources'], ['rules']);
      final bare = (nodes['bare'] as YamlMap)['context_sources'];
      expect(bare, isA<List>());
      expect(bare, isEmpty);

      final reparsed = parsePipelineYaml(serialized);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      expect(serializePipelineYaml(reparsed.state!), serialized);
    });

    // REQ-PIPELINE-124: the shipped reference pipeline is what "Copy to
    // workspace" serializes; the pipeline's presets and the `bare` node's empty
    // list must reach the server unchanged.
    test('the example-context-presets reference pipeline survives a save',
        skip: platformCorpusSkip, () {
      final source =
          File(platformCorpusPath('packs/reference/pipelines/example-context-presets.yaml'))
              .readAsStringSync();
      final parsed = parsePipelineYaml(source);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final serialized = serializePipelineYaml(parsed.state!);
      final pipeline = (loadYaml(serialized) as YamlMap)['pipeline'] as YamlMap;
      final original = (loadYaml(source) as YamlMap)['pipeline'] as YamlMap;
      expect(pipeline['context_sources'], original['context_sources']);
      expect(pipeline.containsKey('instruction_files'), isFalse);
      final nodes = pipeline['nodes'] as YamlMap;
      final originalNodes = original['nodes'] as YamlMap;
      for (final key in ['override', 'bare']) {
        expect((nodes[key] as YamlMap)['context_sources'],
            (originalNodes[key] as YamlMap)['context_sources']);
      }
      expect((nodes['bare'] as YamlMap)['context_sources'], isEmpty);
      expect((nodes['step'] as YamlMap).containsKey('context_sources'), isFalse);
    });

    // Bug #7 (REQ-UI-023): hand-written demo YAML carries explicit `uuid:`
    // fields distinct from the human-readable YAML map keys, and writes
    // input refs against the map keys (e.g., `${nodes.main.output}`). The
    // parser must still rewrite those refs to point at the node uuid so
    // the canvas can resolve every edge — otherwise the entire pipeline
    // renders disconnected.
    test('Bug #7: rewrites input refs from map key to uuid when they differ',
        () {
      const yaml = '''
pipeline:
  id: dev-demo

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      name: 'Start #1'
      type: start
      run_lane: main
    describe:
      uuid: 91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910
      name: 'Agent #2'
      type: agent
      contract: noop:echo
      input:
        upstream_output: "\${nodes.main.output}"
    validate:
      uuid: 5e53fd1f-f3af-411b-81a6-d59e1a277eaa
      name: 'Script #3'
      type: script
      script: validate.py
      input:
        upstream_output: "\${nodes.describe.output}"
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    fail_branch:
      uuid: d7e8f901-2345-6789-abcd-ef0123456789
      name: 'Script #4'
      type: script
      script: notify.py
      input:
        upstream_output: "\${nodes.validate.validation_failed}"
    ok_branch:
      uuid: 3254dd67-034b-4cac-983c-2a1be304b6bb
      name: 'Pipeline #5'
      type: pipeline
      pipeline: sub
      input:
        upstream_output: "\${nodes.validate.validated}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      expect(result.migrated, isFalse,
          reason: 'every node has uuid + name; no migration expected');

      final nodesById = {for (final n in result.state!.nodes) n.id: n};
      final mainId = '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e';
      final describeId = '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910';
      final validateId = '5e53fd1f-f3af-411b-81a6-d59e1a277eaa';
      final failId = 'd7e8f901-2345-6789-abcd-ef0123456789';
      final okId = '3254dd67-034b-4cac-983c-2a1be304b6bb';

      expect(nodesById[describeId]!.input, '$mainId.output');
      expect(nodesById[validateId]!.input, '$describeId.output');
      expect(nodesById[failId]!.input, '$validateId.validation_failed');
      expect(nodesById[okId]!.input, '$validateId.validated');

      bool hasEdge(String source, String target, {String? channel}) =>
          result.state!.edges.any((e) =>
              e.source == source &&
              e.target == target &&
              e.outputChannel == channel);

      expect(hasEdge(mainId, describeId), isTrue,
          reason: 'main → describe edge must resolve via uuid');
      expect(hasEdge(describeId, validateId), isTrue);
      expect(hasEdge(validateId, failId, channel: 'validation_failed'),
          isTrue,
          reason: 'multi-output default channel edge must resolve');
      expect(hasEdge(validateId, okId, channel: 'validated'), isTrue,
          reason: 'multi-output mapped channel edge must resolve');

      // No edge should dangle against the human-readable map keys.
      for (final e in result.state!.edges) {
        expect(nodesById.containsKey(e.source), isTrue,
            reason: 'edge source ${e.source} should be a node uuid');
        expect(nodesById.containsKey(e.target), isTrue,
            reason: 'edge target ${e.target} should be a node uuid');
      }
    });
  });

  // REQ-UI-025: legacy migration preserves the author's YAML map key as the
  // default node name (instead of the synthetic "Type #N") when the key carries
  // semantic intent. The synthetic default remains the fallback for
  // empty/whitespace-only keys and for keys that are themselves UUID v4.
  group('REQ-UI-025: YAML map key preserved as migrated name', () {
    // AC-001 / AC-005(a): a human-readable map key becomes the migrated name.
    test('AC-001: human-readable map keys become the migrated names', () {
      const yaml = '''
pipeline:
  id: legacy
  nodes:
    regions:
      type: fan-out
      items:
        - us-east
    sync:
      type: merge
      input: regions.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      expect(result.migrated, isTrue);
      final names = {for (final n in result.state!.nodes) n.mapKey: n.name};
      expect(names['regions'], 'regions');
      expect(names['sync'], 'sync');
    });

    // OQ-001: all-numeric keys are human-readable — a node keyed `1` migrates
    // to name `1`, not the synthetic default.
    test('AC-001: an all-numeric map key is treated as human-readable', () {
      const yaml = '''
pipeline:
  id: legacy
  nodes:
    "1":
      type: script
      script: x.sh
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      expect(result.state!.nodes.single.name, '1');
    });

    // AC-002 / AC-005(b): a UUID-v4 map key falls back to the synthetic default.
    test('AC-002: a UUID-v4 map key falls back to the synthetic default', () {
      const yaml = '''
pipeline:
  id: legacy
  nodes:
    a7b8c9d0-e1f2-4a3b-8c5d-e6f7a8b9c0d1:
      type: fan-out
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final node = result.state!.nodes.single;
      // Position 1, type fan-out → synthetic "Fan-out #1".
      expect(node.name, 'Fan-out #1');
      expect(node.name, isNot('a7b8c9d0-e1f2-4a3b-8c5d-e6f7a8b9c0d1'));
    });

    // OQ-001: an empty / whitespace-only map key also falls back — it carries
    // no display value.
    test('AC-002: a whitespace-only map key falls back to the synthetic default',
        () {
      const yaml = '''
pipeline:
  id: legacy
  nodes:
    "  ":
      type: script
      script: x.sh
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      expect(result.state!.nodes.single.name, 'Script #1');
    });

    // AC-005(c): a node with an explicit `name:` is left unchanged (regression
    // guard — the migration branch must not overwrite an author-set name).
    test('AC-005: an explicit name is left unchanged', () {
      const yaml = '''
pipeline:
  id: legacy
  nodes:
    regions:
      name: My Regions
      type: fan-out
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      expect(result.state!.nodes.single.name, 'My Regions');
    });

    // AC-003: the migrated name survives a save -> reopen cycle. A legacy
    // `regions:` fan-out, once migrated and saved, must reopen with
    // `name: regions`, not `Fan-out #N`.
    test('AC-003: the migrated name round-trips through save -> reopen', () {
      const legacy = '''
pipeline:
  id: legacy
  nodes:
    main:
      type: start
      branch: main
    regions:
      type: fan-out
      items:
        - us-east
      input: main.output
''';
      final migrated = parsePipelineYaml(legacy);
      expect(migrated.isSuccess, isTrue, reason: migrated.error);
      final regions =
          migrated.state!.nodes.firstWhere((n) => n.mapKey == 'regions');
      expect(regions.name, 'regions');

      final saved = serializePipelineYaml(migrated.state!);
      final reopened = parsePipelineYaml(saved);
      expect(reopened.isSuccess, isTrue, reason: reopened.error);
      expect(reopened.migrated, isFalse,
          reason: 'a saved pipeline carries uuid + name; no re-migration');
      final reopenedRegions =
          reopened.state!.nodes.firstWhere((n) => n.mapKey == 'regions');
      expect(reopenedRegions.name, 'regions');
    });
  });

  // REQ-UI-025 AC-004: the pipelines the demo workspace ships — under
  // `demo/pipelines/` and, for the single-construct fan-out references, the
  // `reference` pack — are legacy-format migration fixtures (nodes carry
  // `uuid:` but no `name:`). Opening them in the editor must surface their
  // YAML-key names rather than synthetic "Type #N" labels.
  // Files are read from disk relative to the `ui/` package root
  // (`Directory.current` during `flutter test`), the same contract the
  // integration scenario loader relies on.
  group('REQ-UI-025 AC-004: demo pipelines render with YAML-key names', () {
    Map<String, String?> namesByMapKey(String path) {
      final file = File(path);
      expect(file.existsSync(), isTrue,
          reason: 'demo migration fixture required at $path');
      final result = parsePipelineYaml(file.readAsStringSync());
      expect(result.isSuccess, isTrue, reason: result.error);
      return {for (final n in result.state!.nodes) n.mapKey: n.name};
    }

    test('example-fan-out-static.yaml surfaces begin/regions/sync keys',
        skip: platformCorpusSkip, () {
      final names = namesByMapKey(
          platformCorpusPath('packs/reference/pipelines/example-fan-out-static.yaml'));
      expect(names['begin'], 'begin');
      expect(names['regions'], 'regions');
      expect(names['sync'], 'sync');
    });

    test('example-fan-out-dynamic.yaml surfaces begin/producer/regions/sync keys',
        skip: platformCorpusSkip, () {
      final names = namesByMapKey(
          platformCorpusPath('packs/reference/pipelines/example-fan-out-dynamic.yaml'));
      expect(names['begin'], 'begin');
      expect(names['producer'], 'producer');
      expect(names['regions'], 'regions');
      expect(names['sync'], 'sync');
    });

    test('sub-validate.yaml surfaces the check key',
        skip: platformCorpusSkip, () {
      final names = namesByMapKey(platformCorpusPath('demo/pipelines/sub-validate.yaml'));
      expect(names['check'], 'check');
    });
  });

  // REQ-UI-069 AC-004: removing the properties panel's read-only ID row must
  // not disturb node identity. A pipeline whose nodes carry explicit `uuid:`
  // sidecars distinct from their human map keys (the hand-written demo shape)
  // must survive a load -> save cycle with every uuid and every map key
  // identical, in the same order, with no regeneration or omission.
  group('REQ-UI-069: node identity survives a load/save round-trip', () {
    const uuidSidecarYaml = '''
pipeline:
  id: identity-pipeline
  next_node_index: 4

  nodes:
    main:
      uuid: 11111111-aaaa-4aaa-8aaa-111111111111
      name: 'Trigger'
      type: start
      run_lane: main
    describe:
      uuid: 22222222-bbbb-4bbb-8bbb-222222222222
      name: 'Describe'
      type: script
      script: describe.sh
      input: main.output
    validate:
      uuid: 33333333-cccc-4ccc-8ccc-333333333333
      name: 'Validate'
      type: agent
      contract: validate
      input: describe.output
''';

    // Reads the node map keys and their `uuid:` values, in document order,
    // straight out of the YAML text so the assertion sees what was written to
    // disk rather than a re-parsed model.
    List<String> mapKeysOf(String yaml) => RegExp(r'^    ([a-z][a-z0-9_]*):$',
            multiLine: true)
        .allMatches(yaml)
        .map((m) => m.group(1)!)
        .toList();

    List<String> uuidsOf(String yaml) =>
        RegExp(r'^      uuid: (.+)$', multiLine: true)
            .allMatches(yaml)
            .map((m) => m.group(1)!.trim())
            .toList();

    test('every uuid and map key is preserved verbatim and in order', () {
      final parsed = parsePipelineYaml(uuidSidecarYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      expect(parsed.migrated, isFalse,
          reason: 'every node already carries a uuid; no migration may run');

      final serialized = serializePipelineYaml(parsed.state!);

      expect(mapKeysOf(serialized), mapKeysOf(uuidSidecarYaml),
          reason: 'AC-004: node map keys survive unchanged and in order');
      expect(uuidsOf(serialized), uuidsOf(uuidSidecarYaml),
          reason: 'AC-004: uuid values survive unchanged and in order');
      expect(uuidsOf(serialized).length, 3,
          reason: 'AC-004: no uuid may be omitted on save');
    });

    test('a second round-trip is a fixed point', () {
      final once =
          serializePipelineYaml(parsePipelineYaml(uuidSidecarYaml).state!);
      final twice = serializePipelineYaml(parsePipelineYaml(once).state!);

      expect(twice, once,
          reason: 'AC-004: repeated load/save cycles regenerate nothing');
    });

    test('the model keeps uuid as id and the short id as mapKey', () {
      final nodes = parsePipelineYaml(uuidSidecarYaml).state!.nodes;

      expect(nodes.map((n) => n.id).toList(), [
        '11111111-aaaa-4aaa-8aaa-111111111111',
        '22222222-bbbb-4bbb-8bbb-222222222222',
        '33333333-cccc-4ccc-8ccc-333333333333',
      ]);
      expect(nodes.map((n) => n.mapKey).toList(),
          ['main', 'describe', 'validate']);
    });
  });

  group('serializePipelineYaml', () {
    test('round-trips valid YAML without data loss', () {
      final parsed = parsePipelineYaml(_validYaml);
      final serialized = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serialized);

      expect(reparsed.isSuccess, isTrue);
      expect(reparsed.state!.nodes.length, parsed.state!.nodes.length);

      for (final original in parsed.state!.nodes) {
        final roundTripped =
            reparsed.state!.nodes.firstWhere((n) => n.id == original.id);
        expect(roundTripped.type, original.type);
        expect(roundTripped.runLane, original.runLane);
        expect(roundTripped.contract, original.contract);
        expect(roundTripped.script, original.script);
        expect(roundTripped.condition, original.condition);
      }
    });

    test('round-trips a typed outputs schema verbatim (REQ-PIPELINE-032)', () {
      // A typed `outputs:` block (no `mode:` key) must survive load -> save
      // unchanged and must not be coerced into a REQ-PIPELINE-020 routing block.
      const yaml = '''
pipeline:
  id: typed
  nodes:
    begin:
      uuid: 2b6f1d2a-9c4e-4f7a-8d31-1e5a7c0b9f10
      type: start
      run_lane: main
    produce:
      uuid: 7d9a4c11-3e62-4a18-bf25-0c84d6e2a3b7
      type: script
      script: emit.sh
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        summary:
          type: string
        decision:
          type: enum
          values: ["approve", "reject"]
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final produceId = '7d9a4c11-3e62-4a18-bf25-0c84d6e2a3b7';
      final produce =
          parsed.state!.nodes.firstWhere((n) => n.id == produceId);
      // Not mis-parsed as a routing block.
      expect(produce.outputs, isNull);
      expect(produce.typedOutputs, isNotNull);
      expect(produce.typedOutputs!.containsKey('summary'), isTrue);
      expect(produce.typedOutputs!.containsKey('decision'), isTrue);

      // Round-trips faithfully.
      final reparsed = parsePipelineYaml(serializePipelineYaml(parsed.state!));
      expect(reparsed.isSuccess, isTrue);
      final rt = reparsed.state!.nodes.firstWhere((n) => n.id == produceId);
      expect(rt.outputs, isNull);
      expect(rt.typedOutputs, isNotNull);
      final decision = rt.typedOutputs!['decision'] as Map;
      expect(decision['type'], 'enum');
      expect((decision['values'] as List).cast<String>(),
          ['approve', 'reject']);
    });

    // A node's `capabilities:` request and its `result:` marker have no
    // authoring UX and no schema requirement, so dropping them on save
    // produces a pipeline that still loads, still validates and still runs --
    // with the node's sandbox grant silently gone. That is how a node
    // declaring `executables: [gh]` reached the host's own `gh` instead of the
    // one the platform conveyed.
    test('round-trips a node capability request and result marker verbatim',
        () {
      const yaml = '''
pipeline:
  id: granted
  nodes:
    begin:
      uuid: 3c1f8e42-5a7b-4d09-9e63-2f4a8b1c7d05
      type: start
      run_lane: main
    push:
      uuid: 9e2a7b13-6c4d-4f81-a052-8d3b1e6f9a24
      type: script
      script: push.sh
      input:
        upstream_output: "\${nodes.begin.output}"
      capabilities:
        network: true
        credentials:
        - GH_TOKEN
        executables:
        - gh
        - git
      result: true
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      const pushId = '9e2a7b13-6c4d-4f81-a052-8d3b1e6f9a24';

      final reparsed = parsePipelineYaml(serializePipelineYaml(parsed.state!));
      expect(reparsed.isSuccess, isTrue);
      final rt = reparsed.state!.nodes.firstWhere((n) => n.id == pushId);
      // REQ-BUG-005 carries `capabilities:` through [EditorNode.extraFields]
      // rather than a field of its own; `result:` is modelled explicitly.
      final capabilities = rt.extraFields?['capabilities'] as Map?;
      expect(capabilities, isNotNull);
      expect(capabilities!['network'], isTrue);
      expect((capabilities['credentials'] as List).cast<String>(),
          ['GH_TOKEN']);
      expect((capabilities['executables'] as List).cast<String>(),
          ['gh', 'git']);
      expect(rt.result, isTrue);

      // A node that declared nothing stays undeclared -- the passthrough must
      // not invent a grant.
      final begin = reparsed.state!.nodes
          .firstWhere((n) => n.id == '3c1f8e42-5a7b-4d09-9e63-2f4a8b1c7d05');
      expect(begin.extraFields?['capabilities'], isNull);
      expect(begin.result, isNull);
    });

    // REQ-UI-037: an inline-prompt agent's `prompt:` must survive
    // load -> save unchanged, including multi-paragraph content (which the
    // serializer emits as a literal block scalar like `script:`).
    test('round-trips an inline-prompt agent node', () {
      const yaml = '''
pipeline:
  id: inline
  nodes:
    begin:
      uuid: 1a2b3c4d-0000-4000-8000-000000000001
      type: start
      branch: main
    summarise:
      uuid: 1a2b3c4d-0000-4000-8000-000000000002
      type: agent
      prompt: "Summarise: \${nodes.begin.output}"
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final summarise = parsed.state!.nodes
          .firstWhere((n) => n.mapKey == 'summarise');
      expect(summarise.prompt, 'Summarise: \${nodes.begin.output}');
      expect(summarise.contract, isNull);

      final reparsed = parsePipelineYaml(serializePipelineYaml(parsed.state!));
      expect(reparsed.isSuccess, isTrue);
      final rt = reparsed.state!.nodes
          .firstWhere((n) => n.mapKey == 'summarise');
      expect(rt.prompt, 'Summarise: \${nodes.begin.output}');
      expect(rt.contract, isNull);
    });

    // REQ-UI-139: a file-sourced agent's `prompt_file:` survives
    // load -> save as its own key, not as passthrough extras.
    test('round-trips a prompt_file agent node', () {
      const yaml = '''
pipeline:
  id: filed
  nodes:
    begin:
      uuid: 1a2b3c4d-0000-4000-8000-000000000001
      type: start
      branch: main
    summarise:
      uuid: 1a2b3c4d-0000-4000-8000-000000000002
      type: agent
      prompt_file: "reference:prompts/summarise.md"
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final node =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'summarise');
      expect(node.promptFile, 'reference:prompts/summarise.md');
      expect(node.prompt, isNull);
      expect(node.extraFields?.containsKey('prompt_file') ?? false, isFalse);

      final serialized = serializePipelineYaml(parsed.state!);
      expect('prompt_file:'.allMatches(serialized).length, 1);
      final rt = parsePipelineYaml(serialized)
          .state!
          .nodes
          .firstWhere((n) => n.mapKey == 'summarise');
      expect(rt.promptFile, 'reference:prompts/summarise.md');
    });

    // REQ-UI-037 AC-008a: `contract:` and `prompt:` compose on agent nodes
    // (REQ-PIPELINE-036 amended form) — hand-edited YAML carrying both is
    // preserved verbatim through load and save; the loader never strips a
    // valid contract from an engine-valid both-set node.
    test('preserves both contract and prompt on a both-set agent node', () {
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    both:
      uuid: 1a2b3c4d-0000-4000-8000-000000000003
      type: agent
      contract: summarize-results
      prompt: "Summarise the results"
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final both =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'both');
      expect(both.prompt, 'Summarise the results');
      expect(both.contract, 'summarize-results',
          reason: 'composable form: a non-empty prompt must not strip a valid '
              'contract on an agent node (REQ-PIPELINE-036)');

      final serialized = serializePipelineYaml(parsed.state!);
      expect(serialized, contains('contract: summarize-results'),
          reason: 'a save must round-trip the engine-valid both-set node '
              'intact — no field is dropped');
      expect(serialized, contains('prompt:'));

      final reparsed =
          parsePipelineYaml(serializePipelineYaml(parsed.state!));
      expect(reparsed.isSuccess, isTrue);
      final rt = reparsed.state!.nodes.firstWhere((n) => n.mapKey == 'both');
      expect(rt.contract, 'summarize-results');
      expect(rt.prompt, 'Summarise the results');
    });

    // bug-004: an empty-string prompt is absent, not present — `prompt: ""`
    // must not win over a real contract, or the save would round-trip an
    // agent node with no contract and no usable prompt (engine-invalid).
    test('keeps contract when an agent node carries an empty prompt', () {
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    hollow:
      uuid: 1a2b3c4d-0000-4000-8000-000000000006
      type: agent
      contract: summarize-results
      prompt: ""
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final node =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'hollow');
      expect(node.contract, 'summarize-results',
          reason: 'an empty prompt is treated as absent, so the contract '
              'must survive load-time normalization');
      expect(node.prompt, isNull);

      final serialized = serializePipelineYaml(parsed.state!);
      expect(serialized, contains('contract: summarize-results'));
      expect(serialized, isNot(contains('prompt:')));
    });

    test('keeps contract when an agent node carries a whitespace-only prompt',
        () {
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    blankprompt:
      uuid: 1a2b3c4d-0000-4000-8000-000000000007
      type: agent
      contract: summarize-results
      prompt: "   "
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final node =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'blankprompt');
      expect(node.contract, 'summarize-results');
      expect(node.prompt, isNull);
    });

    test('keeps contract on an agent node without a prompt', () {
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    bound:
      uuid: 1a2b3c4d-0000-4000-8000-000000000004
      type: agent
      contract: summarize-results
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final bound =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'bound');
      expect(bound.contract, 'summarize-results');
      expect(bound.prompt, isNull);
    });

    test('leaves non-agent node fields untouched by prompt normalization', () {
      // An agent router node keeps both its contract and its prompt verbatim — the
      // empty-prompt coercion is scoped to agent nodes only (bug-005).
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    gate:
      uuid: 1a2b3c4d-0000-4000-8000-000000000005
      type: agent_router
      contract: evaluate-gate
      prompt: "stray text"
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final gate =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'gate');
      expect(gate.contract, 'evaluate-gate');
      expect(gate.prompt, 'stray text');
    });

    // bug-005: the empty-prompt coercion is agent-only. A non-agent node
    // hand-edited with `prompt: ""` round-trips its empty prompt verbatim —
    // the agent-scoped normalization must never touch it.
    test('keeps an empty prompt on a non-agent node verbatim', () {
      const yaml = '''
pipeline:
  id: exclusivity
  nodes:
    hollowgate:
      uuid: 1a2b3c4d-0000-4000-8000-000000000008
      type: agent_router
      contract: evaluate-gate
      prompt: ""
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);
      final gate =
          parsed.state!.nodes.firstWhere((n) => n.mapKey == 'hollowgate');
      expect(gate.contract, 'evaluate-gate');
      expect(gate.prompt, '',
          reason: 'the empty-prompt coercion is agent-only, so a non-agent '
              'node keeps its empty prompt verbatim (bug-005)');
    });

    test('round-trips a multi-paragraph prompt as a literal block scalar', () {
      const prompt = 'First paragraph of instructions.\n'
          '\n'
          'Second paragraph referencing \${nodes.begin.output}.\n';
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'begin', type: DagNodeKind.start, runLane: 'main'),
          EditorNode(id: 'ask', type: DagNodeKind.agent, prompt: prompt),
        ],
        edges: const [EditorEdge(source: 'begin', target: 'ask')],
      );

      final yaml = serializePipelineYaml(state);
      expect(yaml, contains('prompt: |'));

      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue);
      final ask = reparsed.state!.nodes.firstWhere((n) => n.id == 'ask');
      expect(ask.prompt, prompt);
    });

    test('round-trips a multi-line script as a literal block scalar', () {
      // REQ-PIPELINE-027 demo feedback Bug #1: a single-quoted YAML scalar
      // folds newlines into spaces, collapsing a multi-line script onto one
      // line and breaking `until ... do ... done` under /bin/sh. The
      // serializer must emit a literal block scalar so newlines survive.
      const script = 'echo start\n'
          'until [ -f /tmp/resp ]; do sleep 0.1; done\n'
          'echo done\n';
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'begin', type: DagNodeKind.start, runLane: 'main'),
          EditorNode(id: 'ask', type: DagNodeKind.script, script: script),
        ],
        edges: const [EditorEdge(source: 'begin', target: 'ask')],
      );

      final yaml = serializePipelineYaml(state);

      // Literal block scalar, never a folded single-quoted scalar.
      expect(yaml, contains('script: |'));
      expect(yaml, isNot(contains("script: 'echo")));

      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue);
      final ask =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'ask');
      expect(ask.script, script);
    });

    test(
        'block scalar preserves a multi-line value with no trailing newline '
        'verbatim (strip chomping)', () {
      // bug-001 / AC-004: a value that does NOT end in a newline must not gain
      // one on the save -> reload round-trip. The serializer emits a strip
      // block scalar (`|-`) for such values so the parsed-back value is verbatim.
      const context = 'First paragraph of guidance.\n'
          '\n'
          'Second paragraph with a \${nodes.start.output} reference.';
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'begin', type: DagNodeKind.start, runLane: 'main'),
          EditorNode(
              id: 'ask',
              type: DagNodeKind.agent,
              contract: 'research',
              additionalContext: context),
        ],
        edges: const [EditorEdge(source: 'begin', target: 'ask')],
      );

      final yaml = serializePipelineYaml(state);
      expect(yaml, contains('additional_context: |-'));

      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue);
      final ask = reparsed.state!.nodes.firstWhere((n) => n.id == 'ask');
      expect(ask.additionalContext, context);
    });

    test(
        'block scalar preserves trailing newlines verbatim across chomping '
        'variants', () {
      // Exercises the shared block-scalar emitter across every trailing-newline
      // count: none (strip `|-`), one (clip `|`), and two-plus (keep `|+`). The
      // keep branch must preserve arbitrary trailing-newline counts verbatim —
      // 3+ trailing newlines previously collapsed to 2 on the round-trip.
      const values = <String>[
        'line one\nline two',
        'line one\nline two\n',
        'line one\nline two\n\n',
        'line one\nline two\n\n\n',
        'line one\nline two\n\n\n\n',
        'para\n\nwith blank interior line\n',
        'para\n\nwith blank interior line\n\n\n',
      ];
      for (final value in values) {
        // The block-scalar emitter is shared: verify the field carried by both
        // REQ-UI-027 (`additional_context`) and REQ-UI-037 (`prompt`) round-trip.
        final state = EditorPipelineState(
          pipelineId: 'p',
          nodes: [
            const EditorNode(
                id: 'begin', type: DagNodeKind.start, runLane: 'main'),
            EditorNode(
                id: 'ask',
                type: DagNodeKind.agent,
                contract: 'research',
                prompt: value,
                additionalContext: value),
          ],
          edges: const [EditorEdge(source: 'begin', target: 'ask')],
        );

        final yaml = serializePipelineYaml(state);
        final reparsed = parsePipelineYaml(yaml);
        expect(reparsed.isSuccess, isTrue,
            reason: 'value must serialize to parseable YAML: '
                '${value.replaceAll('\n', '\\n')}');
        final ask = reparsed.state!.nodes.firstWhere((n) => n.id == 'ask');
        expect(ask.prompt, value,
            reason: 'prompt must round-trip verbatim: '
                '${value.replaceAll('\n', '\\n')}');
        expect(ask.additionalContext, value,
            reason: 'additional_context must round-trip verbatim: '
                '${value.replaceAll('\n', '\\n')}');
      }
    });

    test('produces valid YAML string with uuid in node body', () {
      final state = EditorPipelineState(
        pipelineId: 'test',
        nodes: [
          const EditorNode(id: 'a', type: DagNodeKind.start, runLane: 'main'),
          const EditorNode(id: 'b', type: DagNodeKind.agent, contract: 'test'),
        ],
        edges: [const EditorEdge(source: 'a', target: 'b')],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('a:'));
      expect(yaml, contains('b:'));
      expect(yaml, contains('type: start'));
      // `DagNodeKind.agent` serialises to the canonical `agent` token.
      expect(yaml, contains('type: agent'));
      expect(yaml, contains('uuid: a'));
      expect(yaml, contains('uuid: b'));
    });

    // TC-006: serializer always writes uuid; omits name only when null.
    test('TC-006: uuid is always written in node body', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [const EditorNode(id: 'my-node', type: DagNodeKind.start)],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('uuid: my-node'));
    });

    test('TC-006: name omitted when name is null', () {
      const node = EditorNode(id: 'my-node', type: DagNodeKind.start);
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [node],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, isNot(contains('name:')));
    });

    test('TC-006: name written when name equals node id (no omit-if-default for id)', () {
      const node = EditorNode(id: 'my-node', type: DagNodeKind.start, name: 'my-node');
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [node],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('uuid: my-node'));
      expect(yaml, contains('name: my-node'));
    });

    test('TC-006: name written when name differs from uuid', () {
      const node = EditorNode(
        id: 'abc-uuid',
        type: DagNodeKind.start,
        name: 'My Node',
      );
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [node],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('uuid: abc-uuid'));
      expect(yaml, contains('name: My Node'));
    });

    test('TC-006: round-trip preserves name distinct from uuid', () {
      const node = EditorNode(
        id: 'abc-uuid',
        type: DagNodeKind.agent,
        name: 'Friendly Label',
        contract: 'build',
      );
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [node],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);
      final reparsed = parsePipelineYaml(yaml);

      expect(reparsed.isSuccess, isTrue);
      final result = reparsed.state!.nodes.first;
      expect(result.id, 'abc-uuid');
      expect(result.name, 'Friendly Label');
      expect(result.displayName, 'Friendly Label');
    });
  });

  // FB-008: hand-written demos use author-chosen short IDs as YAML dict
  // keys with `uuid:` sidecars. The serializer must round-trip the short
  // ID (not the uuid) so REQ-PIPELINE-029 — which fatally rejects
  // uuid-shaped dict keys at engine registration — accepts the saved
  // pipeline. Also covers the symmetric requirement that `${nodes.X.Y}`
  // input refs round-trip back to the short-ID source form.
  group('FB-008: short-id map keys preserved on save', () {
    test('round-trips hand-written demo without flipping dict keys to uuid',
        () {
      const yaml = '''
pipeline:
  id: dev-demo

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      name: 'Start #1'
      type: start
      run_lane: main
    validate:
      uuid: 5e53fd1f-f3af-411b-81a6-d59e1a277eaa
      name: 'Script #3'
      type: script
      script: validate.py
      input:
        upstream_output: "\${nodes.main.output}"
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    ok_branch:
      uuid: 3254dd67-034b-4cac-983c-2a1be304b6bb
      name: 'Pipeline #5'
      type: pipeline
      pipeline: sub
      input:
        upstream_output: "\${nodes.validate.validated}"
''';
      final parsed = parsePipelineYaml(yaml);
      expect(parsed.isSuccess, isTrue);

      final serialized = serializePipelineYaml(parsed.state!);

      // Dict keys must be the original author-chosen short IDs; uuids
      // belong only in the `uuid:` sidecar value, never as dict keys.
      expect(serialized, contains('    main:'));
      expect(serialized, contains('    validate:'));
      expect(serialized, contains('    ok_branch:'));
      expect(serialized,
          isNot(contains('    0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e:')));
      expect(serialized,
          isNot(contains('    5e53fd1f-f3af-411b-81a6-d59e1a277eaa:')));
      expect(serialized,
          isNot(contains('    3254dd67-034b-4cac-983c-2a1be304b6bb:')));

      // Every YAML dict key must match REQ-PIPELINE-029's short-ID rule.
      final shortIdPattern = RegExp(r'^[a-z][a-z0-9_]*$');
      for (final line in serialized.split('\n')) {
        final match = RegExp(r'^    ([^:\s]+):$').firstMatch(line);
        if (match != null) {
          expect(shortIdPattern.hasMatch(match.group(1)!), isTrue,
              reason: 'dict key "${match.group(1)}" must match short-ID rule');
        }
      }

      // Uuid sidecar carries the original uuid value.
      expect(serialized, contains('uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e'));
      expect(serialized, contains('uuid: 5e53fd1f-f3af-411b-81a6-d59e1a277eaa'));
    });

    test('serializer converts canonical uuid input refs back to short ID',
        () {
      const yaml = '''
pipeline:
  id: dev-demo

  nodes:
    validate:
      uuid: 5e53fd1f-f3af-411b-81a6-d59e1a277eaa
      name: 'Script #3'
      type: script
      script: validate.py
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
    ok_branch:
      uuid: 3254dd67-034b-4cac-983c-2a1be304b6bb
      name: 'Pipeline #5'
      type: pipeline
      pipeline: sub
      input:
        upstream_output: "\${nodes.validate.validated}"
''';
      final parsed = parsePipelineYaml(yaml);
      final serialized = serializePipelineYaml(parsed.state!);

      // Input ref must render as `${nodes.validate.validated}` — the
      // human-readable short-ID form — not the canonical
      // `${nodes.<uuid>.validated}` form the parser stores internally.
      expect(serialized,
          contains('\${nodes.validate.validated}'));
      expect(
          serialized,
          isNot(contains(
              '\${nodes.5e53fd1f-f3af-411b-81a6-d59e1a277eaa.validated}')));
    });

    test('full round-trip preserves dict keys + input refs', () {
      const yaml = '''
pipeline:
  id: dev-demo

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      name: 'Start #1'
      type: start
      run_lane: main
    describe:
      uuid: 91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910
      name: 'Agent #2'
      type: agent
      contract: noop:echo
      input:
        upstream_output: "\${nodes.main.output}"
''';
      final parsed = parsePipelineYaml(yaml);
      final serialized = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serialized);

      expect(reparsed.isSuccess, isTrue);
      final nodes = reparsed.state!.nodes;

      // Reparsed nodes still resolve by their uuid (the parser canonicalises
      // map keys to uuids internally for edge resolution).
      expect(nodes.any((n) => n.id == '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e'),
          isTrue);
      expect(nodes.any((n) => n.id == '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910'),
          isTrue);

      // Each node's mapKey survives the round-trip.
      final mainNode = nodes
          .firstWhere((n) => n.id == '0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e');
      final describeNode = nodes
          .firstWhere((n) => n.id == '91d3f7a2-1ee0-4c0b-9b95-7ad3c4ebd910');
      expect(mainNode.mapKey, 'main');
      expect(describeNode.mapKey, 'describe');
    });

    test('freshly-added nodes (no YAML source) emit their id as the dict key',
        () {
      // EditorPipelineScreen creates nodes with `new_node_<n>` ids that
      // already conform to REQ-PIPELINE-029's short-ID rule. The
      // constructor defaults mapKey to id, so save just works.
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'new_node_1', type: DagNodeKind.start, runLane: 'main'),
          EditorNode(id: 'new_node_2', type: DagNodeKind.agent, contract: 'x'),
        ],
        edges: const [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('    new_node_1:'));
      expect(yaml, contains('    new_node_2:'));
      expect(yaml, contains('uuid: new_node_1'));
      expect(yaml, contains('uuid: new_node_2'));
    });

    test(
        'unknown source segment in input ref passes through verbatim '
        '(power-user hand-edited refs are not corrupted)', () {
      // Direct construction so we can exercise the case where input
      // references a node not in the pipeline (e.g. a stale ref the user
      // is mid-editing). The serializer must not silently rewrite the
      // source segment; the upstream-ref wrapper (REQ-PIPELINE-028 map
      // form) is non-negotiable because the engine rejects bare strings.
      const node = EditorNode(
        id: 'a',
        type: DagNodeKind.agent,
        input: 'unknown_source.output',
      );
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [node],
        edges: const [],
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml,
          contains('upstream_output: \${nodes.unknown_source.output}'));
    });
  });

  // FB-010: the pipeline-scoped `variables:` block is referenced via
  // `${pipeline.<key>}` substitutions in node bodies. Without parser +
  // serializer round-trip support the editor silently drops the block on
  // save, breaking demo pipelines that depend on it.
  group('FB-010: pipeline.variables round-trip', () {
    test('parser captures the variables block when present', () {
      const yaml = '''
pipeline:
  id: dev-demo
  variables:
    environment: "production"
    region: "eu-west"

  nodes:
    start:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      expect(result.state!.variables, isNotNull);
      expect(result.state!.variables!['environment'], 'production');
      expect(result.state!.variables!['region'], 'eu-west');
    });

    test('parser leaves variables null when the block is absent', () {
      const yaml = '''
pipeline:
  id: dev-demo

  nodes:
    start:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
''';
      final result = parsePipelineYaml(yaml);
      expect(result.state!.variables, isNull);
    });

    test('serializer emits the variables block when non-empty', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        variables: const {'environment': 'production', 'region': 'eu-west'},
      );
      final yaml = serializePipelineYaml(state);

      expect(yaml, contains('  variables:'));
      expect(yaml, contains('    environment: production'));
      expect(yaml, contains('    region: eu-west'));
    });

    test('serializer omits the variables block when null or empty', () {
      final stateNull = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
      );
      expect(serializePipelineYaml(stateNull), isNot(contains('variables:')));

      final stateEmpty = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        variables: const {},
      );
      expect(serializePipelineYaml(stateEmpty), isNot(contains('variables:')));
    });

    test('round-trip preserves the variables block', () {
      const yaml = '''
pipeline:
  id: dev-demo
  variables:
    environment: "production"

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
''';
      final parsed = parsePipelineYaml(yaml);
      final serialized = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serialized);

      expect(reparsed.isSuccess, isTrue);
      expect(reparsed.state!.variables, isNotNull);
      expect(reparsed.state!.variables!['environment'], 'production');
    });
  });

  // bug-002: the pipeline-level `inputs:` block (REQ-PIPELINE-035) declares
  // external inputs that node params reference via `${pipeline.<input_id>}`.
  // Without parser + serializer round-trip support the editor silently dropped
  // the whole block on save, leaving those refs undeclared so the engine
  // FATALed at run start (the git-optimize run blocker). The block carries
  // nested maps and a `choices:` list, so the round-trip must preserve depth.
  group('bug-002: pipeline.inputs round-trip', () {
    const inputsYaml = '''
pipeline:
  id: git-optimize

  inputs:
    source_branch:
      type: branch
      label: "Source branch to optimize"
      source: external
    target_branch:
      type: branch
      source: external
      default: ""
    mode:
      type: choice
      source: external
      default: "default"
      choices:
        - default
        - 2-pass

  nodes:
    begin:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
    check:
      uuid: 1665bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: script
      script: check.sh
      input:
        upstream_output: "\${nodes.begin.output}"
        source_branch: "\${pipeline.source_branch}"
        mode: "\${pipeline.mode}"
''';

    test('parser captures the inputs block with nested maps and lists', () {
      final result = parsePipelineYaml(inputsYaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final inputs = result.state!.inputs;
      expect(inputs, isNotNull);
      expect(inputs!.keys,
          containsAll(<String>['source_branch', 'target_branch', 'mode']));
      final mode = inputs['mode'] as Map;
      expect(mode['type'], 'choice');
      expect(mode['default'], 'default');
      expect(mode['choices'], ['default', '2-pass']);
    });

    test('parser leaves inputs null when the block is absent', () {
      const yaml = '''
pipeline:
  id: p

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
''';
      expect(parsePipelineYaml(yaml).state!.inputs, isNull);
    });

    test('serializer emits the inputs block with its choices list', () {
      final state = EditorPipelineState(
        pipelineId: 'git-optimize',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        inputs: const {
          'mode': {
            'type': 'choice',
            'source': 'external',
            'default': 'default',
            'choices': ['default', '2-pass'],
          },
        },
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, contains('  inputs:'));
      expect(yaml, contains('    mode:'));
      expect(yaml, contains('      type: choice'));
      expect(yaml, contains('      choices:'));
      expect(yaml, contains('        - default'));
      expect(yaml, contains('        - 2-pass'));
    });

    test('serializer omits the inputs block when null or empty', () {
      final stateNull = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
      );
      expect(serializePipelineYaml(stateNull), isNot(contains('inputs:')));

      final stateEmpty = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        inputs: const {},
      );
      expect(serializePipelineYaml(stateEmpty), isNot(contains('inputs:')));
    });

    test('round-trip preserves the inputs block and the node refs that '
        'depend on it', () {
      final parsed = parsePipelineYaml(inputsYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      final serialized = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serialized);

      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final inputs = reparsed.state!.inputs;
      expect(inputs, isNotNull,
          reason: 'inputs block must survive a save (bug-002)');
      expect((inputs!['mode'] as Map)['choices'], ['default', '2-pass']);
      expect((inputs['target_branch'] as Map)['default'], '');
      // The node param refs that depend on the inputs block must survive too,
      // otherwise the engine would find them undeclared at registration.
      expect(serialized, contains('\${pipeline.source_branch}'));
      expect(serialized, contains('\${pipeline.mode}'));
    });
  });

  // REQ-UI-063: the pipeline-level `context:` block declares which
  // InvocationContext fields (cwd, branch, worktree, repo_root) are relevant
  // to the launch dialog. Without parser + serializer round-trip support the
  // editor would silently drop the block on save, hiding the field from the
  // launch dialog and leaving any node param referencing
  // `${pipeline.<field>}` undeclared — the same failure mode bug-002 fixed
  // for `inputs:`.
  group('REQ-UI-063: pipeline.context round-trip', () {
    const contextYaml = '''
pipeline:
  id: git-commit

  context:
    branch: relevant

  nodes:
    begin:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
    check:
      uuid: 1665bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: script
      script: check.sh
      input:
        upstream_output: "\${nodes.begin.output}"
        target_branch: "\${pipeline.branch}"
''';

    test('parser captures the context block', () {
      final result = parsePipelineYaml(contextYaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final context = result.state!.context;
      expect(context, isNotNull);
      expect(context!['branch'], 'relevant');
    });

    test('parser leaves context null when the block is absent', () {
      const yaml = '''
pipeline:
  id: p

  nodes:
    main:
      uuid: 0555bbc4-1e00-41ae-9cc2-ed95ce3b5f2e
      type: start
      run_lane: main
''';
      expect(parsePipelineYaml(yaml).state!.context, isNull);
    });

    test('serializer emits the context block', () {
      final state = EditorPipelineState(
        pipelineId: 'git-commit',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        context: const {'branch': 'relevant'},
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, contains('  context:'));
      expect(yaml, contains('    branch: relevant'));
    });

    test('serializer omits the context block when null or empty', () {
      final stateNull = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
      );
      expect(serializePipelineYaml(stateNull), isNot(contains('context:')));

      final stateEmpty = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        context: const {},
      );
      expect(serializePipelineYaml(stateEmpty), isNot(contains('context:')));
    });

    test('round-trip preserves the context block and the node ref that '
        'depends on it', () {
      final parsed = parsePipelineYaml(contextYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      final serialized = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(serialized);

      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final context = reparsed.state!.context;
      expect(context, isNotNull,
          reason: 'context block must survive a save (REQ-UI-063)');
      expect(context!['branch'], 'relevant');
      // The node param ref that depends on the context block must survive
      // too, otherwise the engine would find it undeclared at registration.
      expect(serialized, contains('\${pipeline.branch}'));
    });
  });

  // bug-010: plain scalar VALUES that look like YAML 1.1 booleans/null must be
  // quoted on serialize, the same way Bug #6 already quotes map KEYS.
  //
  // Root cause: Dart's `package:yaml` (YAML 1.2 core schema) resolves only
  // `true`/`false` as booleans, so `choices: [Yes, No]` round-trips fine
  // through the editor's own parse/serialize cycle. The server validates the
  // saved YAML with PyYAML, which follows the YAML 1.1 resolver and treats
  // `yes`/`no`/`on`/`off` (case-insensitively) as booleans too — so an
  // unquoted `No` silently became Python `False`, tripping the JSON-schema
  // `type: string` check on `pipeline.inputs.<id>.choices[n]` and rejecting
  // the save with "Schema validation failed: False is not of type 'string'"
  // for a save that never touched the inputs block at all (reproduced by
  // toggling `interactive` on an unrelated script node and saving).
  group('bug-010: YAML 1.1 reserved-word scalar values are quoted', () {
    test('choices entries that look like YAML 1.1 booleans are quoted', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        inputs: const {
          'approval_gate': {
            'type': 'choice',
            'label': 'Approve?',
            'source': 'hitl',
            'hitl_node': 'approve',
            'choices': ['Yes', 'No'],
          },
        },
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, contains("- 'Yes'"));
      expect(yaml, contains("- 'No'"));
      expect(yaml, isNot(contains('\n        - Yes')));
      expect(yaml, isNot(contains('\n        - No')));

      // Re-parsing with a YAML-1.1-accurate resolver (what the server's
      // PyYAML actually does) must still see the values as strings — the
      // regression this test guards against changes semantics only under a
      // YAML 1.1 loader, so asserting purely against Dart's own (YAML 1.2)
      // re-parse would not catch it.
      final approvalGate =
          (parsePipelineYaml(yaml).state!.inputs!['approval_gate'] as Map)
              ['choices'] as List;
      expect(approvalGate, ['Yes', 'No']);
    });

    test('a node field value equal to a reserved YAML token is quoted', () {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
          EditorNode(
            id: 'n2',
            type: DagNodeKind.script,
            script: 'x.sh',
            additionalContext: 'no',
          ),
        ],
        edges: const [],
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, contains("additional_context: 'no'"));
    });
  });

  // bug-012: the same client/server resolver mismatch bug-010 fixed for
  // booleans also applies to ISO-8601 date/timestamp scalars (PyYAML retypes
  // them to datetime objects) and to `+`/underscore-grouped integer forms.
  group('bug-012: date/timestamp and extra number forms are quoted', () {
    String serializeChoice(String value) {
      final state = EditorPipelineState(
        pipelineId: 'p',
        nodes: const [
          EditorNode(id: 'main', type: DagNodeKind.start, runLane: 'main'),
        ],
        edges: const [],
        inputs: {
          'gate': {
            'type': 'choice',
            'label': 'Pick',
            'choices': [value],
          },
        },
      );
      return serializePipelineYaml(state);
    }

    test('an ISO-8601 date value is quoted and round-trips as a string', () {
      final yaml = serializeChoice('2024-01-01');
      expect(yaml, contains("- '2024-01-01'"));
      final choices =
          (parsePipelineYaml(yaml).state!.inputs!['gate'] as Map)['choices']
              as List;
      expect(choices, ['2024-01-01']);
    });

    test('an ISO-8601 timestamp value is quoted', () {
      final yaml = serializeChoice('2024-01-01T10:00:00');
      expect(yaml, contains("- '2024-01-01T10:00:00'"));
    });

    test('a space-separated timestamp value is quoted', () {
      final yaml = serializeChoice('2024-01-01 10:00:00');
      expect(yaml, contains("- '2024-01-01 10:00:00'"));
    });

    test('a leading-plus integer value is quoted', () {
      final yaml = serializeChoice('+1');
      expect(yaml, contains("- '+1'"));
    });

    test('an underscore-grouped integer value is quoted', () {
      final yaml = serializeChoice('1_000');
      expect(yaml, contains("- '1_000'"));
    });

    test('a plain non-date string is left unquoted', () {
      final yaml = serializeChoice('approved');
      expect(yaml, contains('- approved'));
      expect(yaml, isNot(contains("- 'approved'")));
    });
  });

  // REQ-PIPELINE-015 AC-001 / AC-004: auto_start parsing and serialization.
  group('auto_start field', () {
    test('absent field defaults to false (backward compatibility)', () {
      final result = parsePipelineYaml(_validYaml);
      expect(result.isSuccess, isTrue);
      expect(result.state!.autoStart, isFalse);
    });

    test('explicit true is parsed as true', () {
      const yaml = '''
pipeline:
  id: t
  auto_start: true

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      expect(result.state!.autoStart, isTrue);
    });

    test('explicit false is parsed as false', () {
      const yaml = '''
pipeline:
  id: t
  auto_start: false

  nodes:
    start:
      uuid: start
      name: 'Start #1'
      type: start
      run_lane: main
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      expect(result.state!.autoStart, isFalse);
    });

    test('serializer omits auto_start when false (omit-if-default)', () {
      const state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [EditorNode(id: 'a', type: DagNodeKind.start, runLane: 'main')],
        edges: [],
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, isNot(contains('auto_start')));
    });

    test('serializer emits auto_start: true when set', () {
      const state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [EditorNode(id: 'a', type: DagNodeKind.start, runLane: 'main')],
        edges: [],
        autoStart: true,
      );
      final yaml = serializePipelineYaml(state);
      expect(yaml, contains('auto_start: true'));
    });

    test('round-trip preserves auto_start: true', () {
      const state = EditorPipelineState(
        pipelineId: 'p',
        nodes: [EditorNode(id: 'a', type: DagNodeKind.start, runLane: 'main')],
        edges: [],
        autoStart: true,
      );
      final yaml = serializePipelineYaml(state);
      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue);
      expect(reparsed.state!.autoStart, isTrue);
    });
  });

  // REQ-UI-033 AC-005: `type: hitl` was removed (REQ-PIPELINE-027) --
  // collapsed into `script`/`agent` + `interactive: true`. Any pipeline
  // declaring the retired kind must fail to parse, with an error that
  // references the new spelling, rather than silently loading a
  // DagNodeKind.hitl node (the previous, now-superseded behavior).
  group('REQ-UI-033 AC-005: type: hitl rejection', () {
    test('parsePipelineYaml fails for a node with type: hitl', () {
      const yaml = '''
pipeline:
  id: t

  nodes:
    start-uuid:
      uuid: start-uuid
      name: Start
      type: start
      run_lane: main
    approve-uuid:
      uuid: approve-uuid
      name: Gate
      type: hitl
      label: "Human Approval Gate"
      input: start-uuid.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isFalse);
      expect(result.error, contains('was removed'));
      expect(result.error, contains('interactive: true'));
      expect(result.error, contains('approve-uuid'));
    });

    test('rejects the whole pipeline even when the hitl node is not first',
        () {
      const yaml = '''
pipeline:
  id: t

  nodes:
    main:
      uuid: main
      name: Main
      type: script
      script: build.sh
    approve-uuid:
      uuid: approve-uuid
      name: Gate
      type: hitl
      input: main.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isFalse);
      expect(result.error, contains('was removed'));
    });
  });

  // REQ-PIPELINE-018 regression: a structured `input` block (`input_id`,
  // `label`, `type`, optional `from`) is detected purely by its shape, not by
  // node type (see `looksLikeHitl` in EditorNode.fromYamlEntry) -- it remains
  // valid on any node kind. Exercised here on an `agent` node (the shape's
  // only remaining reachable carrier now that `type: hitl` itself is
  // rejected at parse time) so this still-live parsing/serialization path
  // keeps regression coverage.
  group('structured input block (shape-detected, REQ-PIPELINE-018)', () {
    const _structuredInputYaml = '''
pipeline:
  id: t

  nodes:
    start-uuid:
      uuid: start-uuid
      name: Start
      type: start
      run_lane: main
    approve-uuid:
      uuid: approve-uuid
      name: Gate
      type: agent
      contract: approval-gate
      input:
        input_id: approval_gate
        label: "Approve the validation result?"
        type: choice
        from: start-uuid.output
''';

    test('parses a structured input block without crashing', () {
      final result = parsePipelineYaml(_structuredInputYaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final node = result.state!.nodes.firstWhere((n) => n.id == 'approve-uuid');
      expect(node.type, DagNodeKind.agent);
      expect(node.input, 'start-uuid.output');
      expect(node.inputBlock, isNotNull);
      expect(node.inputBlock!['input_id'], 'approval_gate');
      expect(node.inputBlock!['label'], 'Approve the validation result?');
      expect(node.inputBlock!['type'], 'choice');
    });

    test('derives an edge from the block `from` field', () {
      final result = parsePipelineYaml(_structuredInputYaml);
      expect(result.isSuccess, isTrue);
      expect(
        result.state!.edges.any(
          (e) => e.source == 'start-uuid' && e.target == 'approve-uuid',
        ),
        isTrue,
      );
    });

    test('structured input block without a `from` field parses without an '
        'edge', () {
      const yaml = '''
pipeline:
  id: t

  nodes:
    approve-uuid:
      uuid: approve-uuid
      name: Gate
      type: agent
      contract: approval-gate
      label: "Entry gate"
      input:
        input_id: kickoff
        label: "Describe the change"
        type: text
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final node = result.state!.nodes.first;
      expect(node.input, isNull);
      expect(node.inputBlock, isNotNull);
      expect(node.inputBlock!.containsKey('from'), isFalse);
      expect(result.state!.edges, isEmpty);
    });

    test('round-trips the structured input block through serialization', () {
      final parsed = parsePipelineYaml(_structuredInputYaml);
      expect(parsed.isSuccess, isTrue);
      final yaml = serializePipelineYaml(parsed.state!);
      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final node = reparsed.state!.nodes.firstWhere(
        (n) => n.id == 'approve-uuid',
      );
      expect(node.input, 'start-uuid.output');
      expect(node.inputBlock!['input_id'], 'approval_gate');
      expect(node.inputBlock!['type'], 'choice');
      expect(node.inputBlock!['from'], 'start-uuid.output');
    });

    test('clearing input via copyWith strips `from` on serialization', () {
      final parsed = parsePipelineYaml(_structuredInputYaml);
      final cleared = parsed.state!.nodes
          .firstWhere((n) => n.id == 'approve-uuid')
          .copyWith(input: () => null);
      final yaml = cleared.toYamlMap();
      final block = yaml['input'] as Map<String, dynamic>;
      expect(block.containsKey('from'), isFalse);
      expect(block['input_id'], 'approval_gate');
    });

    test('updating input via copyWith syncs `from` in the block', () {
      final parsed = parsePipelineYaml(_structuredInputYaml);
      final retargeted = parsed.state!.nodes
          .firstWhere((n) => n.id == 'approve-uuid')
          .copyWith(input: () => 'other-uuid.output');
      final yaml = retargeted.toYamlMap();
      final block = yaml['input'] as Map<String, dynamic>;
      expect(block['from'], 'other-uuid.output');
      expect(block['input_id'], 'approval_gate');
    });
  });

  // REQ-UI-023 AC-006 amendment (Arch #1 from local re-review): non-HITL
  // nodes may declare `input:` in the REQ-PIPELINE-028 map form
  // `{<param>: "${nodes.<id>.<channel>}"}`. The editor must parse the form
  // (surfacing the bare upstream ref to the Input field), remember the
  // param key, and re-emit the same shape on save — never collapse to
  // string form, never inject HITL `from`/`input_id`/`label`/`type` keys.
  group('REQ-PIPELINE-028 input_map form (AC-006)', () {
    const _inputMapYaml = '''
pipeline:
  id: input-map
  next_node_index: 2
  nodes:
    src-uuid:
      uuid: src-uuid
      name: 'Start #1'
      type: start
      run_lane: main
    sink-uuid:
      uuid: sink-uuid
      name: 'Agent #2'
      type: agent
      contract: noop
      input:
        upstream_output: "\${nodes.src-uuid.output}"
''';

    test('parses input_map form into bare upstream ref + param key', () {
      final parsed = parsePipelineYaml(_inputMapYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);
      final sink = parsed.state!.nodes.firstWhere((n) => n.id == 'sink-uuid');
      expect(sink.input, 'src-uuid.output',
          reason: 'bare ref is surfaced to the panel Input field');
      expect(sink.inputMapParam, 'upstream_output',
          reason: 'param key is remembered for round-trip');
      expect(sink.inputBlock, isNull,
          reason: 'non-HITL maps must NOT populate inputBlock');
    });

    test('parser derives the canvas edge from the input_map value', () {
      final parsed = parsePipelineYaml(_inputMapYaml);
      final edge = parsed.state!.edges.firstWhere(
        (e) => e.source == 'src-uuid' && e.target == 'sink-uuid',
      );
      expect(edge.outputChannel, isNull,
          reason: 'the implicit `output` channel renders unlabelled');
      expect(edge.isDefault, isFalse);
    });

    test('serializer round-trips input_map form without injecting HITL keys',
        () {
      final parsed = parsePipelineYaml(_inputMapYaml);
      final yaml = serializePipelineYaml(parsed.state!);
      // The re-emitted YAML keeps the map form on sink-uuid.
      expect(yaml, contains('upstream_output: \${nodes.src-uuid.output}'),
          reason: 'param key + ${'\${'}nodes.<id>.<channel>} expression preserved');
      // It does NOT collapse to the legacy string form.
      expect(yaml, isNot(contains('input: src-uuid.output')));
      // And it does NOT inject any HITL keys.
      expect(yaml, isNot(contains('from:')));
      expect(yaml, isNot(contains('input_id:')));
    });

    test(
      'addEdge-style copyWith updates the upstream ref and re-emits map form',
      () {
        final parsed = parsePipelineYaml(_inputMapYaml);
        // Add a third node, then re-target sink's input through copyWith
        // (the controller's addEdge path).
        final retargeted = parsed.state!.nodes
            .firstWhere((n) => n.id == 'sink-uuid')
            .copyWith(input: () => 'other.success');
        final yamlMap = retargeted.toYamlMap();
        final inputBlock = yamlMap['input'] as Map<String, dynamic>;
        expect(inputBlock.keys.toList(), ['upstream_output'],
            reason: 'param key preserved; no extra keys injected');
        expect(inputBlock['upstream_output'], '\${nodes.other.success}',
            reason: 'bare ref re-wrapped into the canonical expression');
      },
    );

    test(
      'multi-entry input_map preserves all params on round-trip',
      () {
        // Regression guard for the bug where a node with two `${nodes...}`
        // input params (e.g., check_preconditions with `target_branch` and
        // `mode`) lost all entries after the first during auto-migration.
        // The parser must store the full block in inputBlock; the serializer
        // must re-emit all entries, syncing only the primary param.
        const multiInputYaml = '''
pipeline:
  id: multi-input
  next_node_index: 3
  nodes:
    src-a:
      uuid: src-a
      name: 'Start #1'
      type: start
      run_lane: main
    src-b:
      uuid: src-b
      name: 'Script #2'
      type: script
      script: b.sh
      input:
        upstream_output: \${nodes.src-a.output}
    sink:
      uuid: sink
      name: 'Script #3'
      type: script
      script: c.sh
      input:
        primary: \${nodes.src-a.output}
        secondary: \${nodes.src-b.output}
''';
        final parsed = parsePipelineYaml(multiInputYaml);
        expect(parsed.isSuccess, isTrue, reason: parsed.error);
        final sink = parsed.state!.nodes.firstWhere((n) => n.id == 'sink');
        // Primary param must be surfaced for canvas edge.
        expect(sink.inputMapParam, 'primary');
        expect(sink.input, 'src-a.output');
        // Full block stored so secondary param survives.
        expect(sink.inputBlock, isNotNull,
            reason: 'multi-entry map must populate inputBlock');
        expect((sink.inputBlock!)['secondary'],
            contains('src-b'),
            reason: 'secondary param preserved verbatim');
        // Round-trip: both params must appear in serialized YAML.
        final yaml = serializePipelineYaml(parsed.state!);
        expect(yaml, contains('primary: \${nodes.src-a.output}'),
            reason: 'primary param round-trips');
        expect(yaml, contains('secondary: \${nodes.src-b.output}'),
            reason: 'secondary param round-trips');
      },
    );

    test(
      'structured input block round-trip still uses the HITL-shape branch '
      '(no regression)',
      () {
        // Negative test: a node loaded with HITL-shaped input keys
        // (`input_id`/`label`/`type`/`from` -- REQ-PIPELINE-018) keeps that
        // dedicated branch, not the newer input_map path. Without this
        // guard, the parser dispatch could regress. Uses `type: agent`
        // rather than the retired `type: hitl` (REQ-UI-033 AC-005) --  the
        // shape check is independent of node type.
        const yaml = '''
pipeline:
  id: hitl-shape-roundtrip
  nodes:
    start-uuid:
      uuid: start-uuid
      name: 'Start #1'
      type: start
      run_lane: main
    gate-uuid:
      uuid: gate-uuid
      name: 'Gate #2'
      type: agent
      contract: approval-gate
      input:
        input_id: gate
        label: 'Approve?'
        type: choice
        from: start-uuid.output
''';
        final parsed = parsePipelineYaml(yaml);
        final gate =
            parsed.state!.nodes.firstWhere((n) => n.id == 'gate-uuid');
        expect(gate.inputBlock, isNotNull,
            reason: 'HITL-shaped keys must populate inputBlock');
        expect(gate.inputMapParam, isNull,
            reason: 'HITL-shape branch must NOT set inputMapParam');
        expect(gate.input, 'start-uuid.output',
            reason: 'surface ref via from');
      },
    );

  });

  // FB-009: editor canvas previously rendered fan-out, merge, and pipeline
  // nodes as agent boxes because the parser collapsed unknown `type:`
  // values onto DagNodeKind.agent. These tests prove every topology
  // construct maps to its own kind and round-trips back to the correct
  // YAML `type` string.
  group('topology node kinds', () {
    test('fan-out YAML parses as DagNodeKind.fanOut', () {
      const yaml = '''
pipeline:
  id: fanout-roundtrip
  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    regions:
      uuid: regions
      name: 'Fan-out #2'
      type: fan-out
      input: begin.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final regions =
          result.state!.nodes.firstWhere((n) => n.id == 'regions');
      expect(regions.type, DagNodeKind.fanOut);
    });

    test('merge YAML parses as DagNodeKind.merge', () {
      const yaml = '''
pipeline:
  id: merge-roundtrip
  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    regions:
      uuid: regions
      name: 'Fan-out #2'
      type: fan-out
      input: begin.output
    sync:
      uuid: sync
      name: 'Merge #3'
      type: merge
      input: regions.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final sync = result.state!.nodes.firstWhere((n) => n.id == 'sync');
      expect(sync.type, DagNodeKind.merge);
    });

    test('pipeline YAML parses as DagNodeKind.pipeline', () {
      const yaml = '''
pipeline:
  id: pipeline-roundtrip
  nodes:
    begin:
      uuid: begin
      name: 'Start #1'
      type: start
      run_lane: main
    sub:
      uuid: sub
      name: 'Pipeline #2'
      type: pipeline
      input: begin.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final sub = result.state!.nodes.firstWhere((n) => n.id == 'sub');
      expect(sub.type, DagNodeKind.pipeline);
    });

    test('fan-out node re-emits with type: fan-out (not agent)', () {
      const node = EditorNode(
        id: 'regions-uuid',
        type: DagNodeKind.fanOut,
        name: 'Regions',
        input: 'begin.output',
      );
      final map = node.toYamlMap();
      expect(map['type'], 'fan-out');
    });

    test('REQ-UI-042: truthy `when` gate round-trips on any node', () {
      const yaml = '''
pipeline:
  id: when-truthy
  nodes:
    begin:
      uuid: begin
      type: start
      branch: main
    gated:
      uuid: gated
      type: script
      script: run.sh
      when: config.enabled
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final gated = result.state!.nodes.firstWhere((n) => n.id == 'gated');
      expect(gated.when, 'config.enabled');
      final map = gated.toYamlMap();
      expect(map['when'], 'config.enabled');
    });

    test('REQ-UI-042: comparison `when` gate round-trips verbatim', () {
      const yaml = '''
pipeline:
  id: when-compare
  nodes:
    begin:
      uuid: begin
      type: start
      branch: main
    gated:
      uuid: gated
      type: agent
      contract: reviewer
      when: config.threshold > 5
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final gated = result.state!.nodes.firstWhere((n) => n.id == 'gated');
      expect(gated.when, 'config.threshold > 5');
      expect(gated.toYamlMap()['when'], 'config.threshold > 5');
    });

    test('REQ-UI-042: node without `when` emits no `when` key', () {
      const node = EditorNode(
        id: 'plain',
        type: DagNodeKind.script,
        script: 'run.sh',
      );
      expect(node.when, isNull);
      expect(node.toYamlMap().containsKey('when'), isFalse);
    });

    test('REQ-UI-042: clearing `when` via copyWith removes it from YAML', () {
      const node = EditorNode(
        id: 'plain',
        type: DagNodeKind.script,
        script: 'run.sh',
        when: 'config.enabled',
      );
      expect(node.toYamlMap()['when'], 'config.enabled');
      final cleared = node.copyWith(when: () => null);
      expect(cleared.when, isNull);
      expect(cleared.toYamlMap().containsKey('when'), isFalse);
    });

    test('REQ-PIPELINE-086: `when_false: continue` round-trips losslessly',
        () {
      const yaml = '''
pipeline:
  id: when-false-continue
  nodes:
    begin:
      uuid: begin
      type: start
      branch: main
    gated:
      uuid: gated
      type: script
      script: run.sh
      when: config.enabled
      when_false: continue
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final gated = result.state!.nodes.firstWhere((n) => n.id == 'gated');
      expect(gated.when, 'config.enabled');
      expect(gated.whenFalse, 'continue');
      final map = gated.toYamlMap();
      expect(map['when'], 'config.enabled');
      expect(map['when_false'], 'continue');
    });

    test('REQ-PIPELINE-086: node without `when_false` emits no `when_false` key',
        () {
      const node = EditorNode(
        id: 'gated',
        type: DagNodeKind.script,
        script: 'run.sh',
        when: 'config.enabled',
      );
      expect(node.whenFalse, isNull);
      expect(node.toYamlMap().containsKey('when_false'), isFalse);
    });

    test('REQ-PIPELINE-086: clearing `when_false` via copyWith removes it from YAML',
        () {
      const node = EditorNode(
        id: 'gated',
        type: DagNodeKind.script,
        script: 'run.sh',
        when: 'config.enabled',
        whenFalse: 'continue',
      );
      expect(node.toYamlMap()['when_false'], 'continue');
      final cleared = node.copyWith(whenFalse: () => null);
      expect(cleared.whenFalse, isNull);
      expect(cleared.toYamlMap().containsKey('when_false'), isFalse);
    });

    test('fan-out with dynamic: true round-trips dynamic field', () {
      const yaml = '''
pipeline:
  id: fanout-dynamic
  nodes:
    begin:
      uuid: begin
      type: start
      run_lane: main
    regions:
      uuid: regions
      type: fan-out
      dynamic: true
      policy: fail_fast
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final regions = result.state!.nodes.firstWhere((n) => n.id == 'regions');
      expect(regions.type, DagNodeKind.fanOut);
      expect(regions.fanOutOver, 'dynamic');
      final map = regions.toYamlMap();
      expect(map['dynamic'], isTrue);
      expect(map.containsKey('items'), isFalse);
    });

    test('fan-out with items list round-trips items field', () {
      const yaml = '''
pipeline:
  id: fanout-static
  nodes:
    begin:
      uuid: begin
      type: start
      run_lane: main
    regions:
      uuid: regions
      type: fan-out
      items:
        - alpha
        - beta
        - gamma
      policy: fail_fast
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final regions = result.state!.nodes.firstWhere((n) => n.id == 'regions');
      expect(regions.type, DagNodeKind.fanOut);
      expect(regions.fanOutOver, 'alpha, beta, gamma');
      final map = regions.toYamlMap();
      expect(map['items'], ['alpha', 'beta', 'gamma']);
      expect(map.containsKey('dynamic'), isFalse);
    });

    test('fan-out parses policy and re-emits it under policy:', () {
      const yaml = '''
pipeline:
  id: fanout-policy
  nodes:
    begin:
      uuid: begin
      type: start
      branch: main
    regions:
      uuid: regions
      type: fan-out
      items:
        - alpha
      policy: partial_success
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final regions = result.state!.nodes.firstWhere((n) => n.id == 'regions');
      expect(regions.fanOutPolicy, 'partial_success');
      expect(regions.items, ['alpha']);
      expect(regions.isDynamic, isFalse);
      expect(regions.toYamlMap()['policy'], 'partial_success');
    });

    test('pipeline node parses and re-emits the pipeline reference', () {
      const yaml = '''
pipeline:
  id: pipeline-ref
  nodes:
    begin:
      uuid: begin
      type: start
      branch: main
    sub:
      uuid: sub
      type: pipeline
      pipeline: sub-validate
      input:
        upstream_output: "\${nodes.begin.output}"
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final sub = result.state!.nodes.firstWhere((n) => n.id == 'sub');
      expect(sub.type, DagNodeKind.pipeline);
      expect(sub.pipelineRef, 'sub-validate');
      expect(sub.toYamlMap()['pipeline'], 'sub-validate');
    });

    test('copyWith preserves and overrides the topology fields', () {
      const node = EditorNode(
        id: 'regions',
        type: DagNodeKind.fanOut,
        items: ['a', 'b'],
        fanOutPolicy: 'fail_fast',
      );
      // Editing an unrelated field (name) preserves the topology fields.
      final renamed = node.copyWith(name: () => 'Regions');
      expect(renamed.items, ['a', 'b']);
      expect(renamed.isDynamic, isFalse);
      expect(renamed.fanOutPolicy, 'fail_fast');

      // Overriding each topology field works and leaves the others intact.
      final toDynamic = node.copyWith(isDynamic: true, items: () => null);
      expect(toDynamic.isDynamic, isTrue);
      expect(toDynamic.items, isNull);
      expect(toDynamic.fanOutPolicy, 'fail_fast');
      expect(toDynamic.fanOutOver, 'dynamic');

      const pipelineNode =
          EditorNode(id: 'sub', type: DagNodeKind.pipeline, pipelineRef: 'x');
      final rewired = pipelineNode.copyWith(pipelineRef: () => 'y');
      expect(rewired.pipelineRef, 'y');
    });

    test('merge node re-emits with type: merge (not agent)', () {
      const node = EditorNode(
        id: 'sync-uuid',
        type: DagNodeKind.merge,
        name: 'Sync',
        input: 'regions.output',
      );
      final map = node.toYamlMap();
      expect(map['type'], 'merge');
    });

    test('merge converge list round-trips losslessly (bug-006)', () {
      // Mirrors packs/git-ops/pipelines/git-optimize.yaml: a merge node
      // declares a `converge:` list of two upstream refs by short map-key.
      // Dropping the list on round-trip leaves the merge node with no
      // upstream and triggers the engine's "requires either 'input' ... or a
      // 'converge' list" FATAL. One of the two converging branches is an
      // interactive approval gate -- `type: script` + `interactive: true`
      // (REQ-PIPELINE-027), not the retired `type: hitl` (REQ-UI-033
      // AC-005) -- since this test's subject is the converge-list
      // mechanism, not the approval node's own type.
      const yaml = '''
pipeline:
  id: converge-roundtrip
  nodes:
    begin:
      uuid: begin
      type: start
      run_lane: main
    route_approval:
      uuid: route-uuid
      type: agent_router
      contract: route
      input: begin.output
    interactive_approval:
      uuid: approval-uuid
      type: script
      interactive: true
      label: Gate
      input: begin.output
    merge_approval:
      uuid: merge-uuid
      type: merge
      label: Merge Approval
      converge:
        - route_approval.auto
        - interactive_approval.output
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue);
      final merge =
          result.state!.nodes.firstWhere((n) => n.id == 'merge-uuid');
      // The list is parsed and its source segments canonicalised to uuids so
      // the converging edges resolve by node.id on the canvas.
      expect(merge.converge, ['route-uuid.auto', 'approval-uuid.output']);
      final convergeEdges =
          result.state!.edges.where((e) => e.target == 'merge-uuid').toList();
      expect(convergeEdges.map((e) => e.source).toSet(),
          {'route-uuid', 'approval-uuid'});

      // Serialize: the source segments resolve back to the author's short
      // map-keys and re-emit as a block sequence under `converge:`.
      final serialized = serializePipelineYaml(result.state!);
      expect(serialized, contains('      converge:'));
      expect(serialized, contains('        - route_approval.auto'));
      expect(serialized, contains('        - interactive_approval.output'));

      // Re-parse the serialized output: the converge list survives intact.
      final reparsed = parsePipelineYaml(serialized);
      expect(reparsed.isSuccess, isTrue);
      final mergeAgain =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'merge-uuid');
      expect(mergeAgain.converge, ['route-uuid.auto', 'approval-uuid.output']);
    });

    test('pipeline node re-emits with type: pipeline (not agent)', () {
      const node = EditorNode(
        id: 'sub-uuid',
        type: DagNodeKind.pipeline,
        name: 'Sub',
        input: 'begin.output',
      );
      final map = node.toYamlMap();
      expect(map['type'], 'pipeline');
    });

    test('defaultNodeName returns sensible labels for new kinds', () {
      expect(defaultNodeName(DagNodeKind.fanOut, 3), 'Fan-out #3');
      expect(defaultNodeName(DagNodeKind.merge, 4), 'Merge #4');
      expect(defaultNodeName(DagNodeKind.pipeline, 5), 'Pipeline #5');
    });

    test('DagNode.fromJson maps wire-format kinds for the monitor', () {
      final fanOutNode = DagNode.fromJson({
        'id': 'a',
        'label': 'regions',
        'kind': 'fan-out',
        'state': 'completed',
      });
      final mergeNode = DagNode.fromJson({
        'id': 'b',
        'label': 'sync',
        'kind': 'merge',
        'state': 'completed',
      });
      final pipelineNode = DagNode.fromJson({
        'id': 'c',
        'label': 'sub',
        'kind': 'pipeline',
        'state': 'completed',
      });
      expect(fanOutNode.kind, DagNodeKind.fanOut);
      expect(mergeNode.kind, DagNodeKind.merge);
      expect(pipelineNode.kind, DagNodeKind.pipeline);
    });

    test('round-trip preserves new-shape input map and hitl: block', () {
      // The top-level `hitl:` block (REQ-PIPELINE-037) is detected purely by
      // the presence of a `hitl:` key on the node (see `fromYamlEntry`'s
      // `rawHitl = yaml['hitl']`), independent of node `type:` -- so this
      // fixture uses `type: script` + `interactive: true`
      // (REQ-PIPELINE-027) rather than the retired `type: hitl`
      // (REQ-UI-033 AC-005) to keep exercising the same still-live parsing
      // path.
      const yaml = '''
pipeline:
  id: round-trip

  nodes:
    start-uuid:
      uuid: start-uuid
      name: Start
      type: start
      run_lane: main
    describe-uuid:
      uuid: describe-uuid
      name: Describe
      type: script
      interactive: true
      label: "Initial Description"
      input:
        upstream_output: "\${nodes.start-uuid.output}"
      hitl:
        input_id: description
        label: "Describe the change"
        type: text
''';
      final result = parsePipelineYaml(yaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      // Edge derived from the ${nodes.<id>.<channel>} reference.
      final initial =
          result.state!.nodes.firstWhere((n) => n.id == 'describe-uuid');
      expect(initial.input, 'start-uuid.output');
      expect(initial.hitlBlock, isNotNull);
      expect(initial.hitlBlock!['input_id'], 'description');

      final serialized = serializePipelineYaml(result.state!);
      final reparsed = parsePipelineYaml(serialized);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final node =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'describe-uuid');
      // Edge source survives the round-trip.
      expect(node.input, 'start-uuid.output');
      // The top-level hitl: block survives so the engine's HITL contract is preserved.
      expect(node.hitlBlock, isNotNull);
      expect(node.hitlBlock!['input_id'], 'description');
      expect(node.hitlBlock!['type'], 'text');
      // The REQ-PIPELINE-028 input_map form survives — the param key is
      // preserved in inputMapParam (commit 7f8d6de moved the map-form data
      // off [inputBlock] onto [inputMapParam] so HITL `hitl:` blocks remain
      // separable from arbitrary input maps). The serializer must emit the
      // map shape with no stray `from`/`input_id`/`label`/`type` keys.
      expect(node.inputMapParam, 'upstream_output');
      expect(node.inputBlock, isNull);
      expect(serialized, contains('upstream_output: \${nodes.start-uuid.output}'));
      expect(serialized, isNot(contains('from:')));
    });
  });

  // REQ-UI-023 AC-001/AC-003: script-node outputs block parses, edges carry
  // channel + isDefault info, and the block round-trips through the
  // serializer without data loss.
  group('script outputs block', () {
    const _outputsYaml = '''
pipeline:
  id: outputs-pipe

  nodes:
    src-uuid:
      uuid: src-uuid
      name: Source
      type: script
      script: validate.py
      outputs:
        mode: return_code
        map:
          success: validated
        default: validation_failed
    pass-uuid:
      uuid: pass-uuid
      name: Pass
      type: agent
      contract: noop
      input: src-uuid.validated
    fail-uuid:
      uuid: fail-uuid
      name: Fail
      type: agent
      contract: notify
      input: src-uuid.validation_failed
''';

    test('parses outputs block on script node', () {
      final result = parsePipelineYaml(_outputsYaml);
      expect(result.isSuccess, isTrue, reason: result.error);
      final src = result.state!.nodes.firstWhere((n) => n.id == 'src-uuid');
      expect(src.outputs, isNotNull);
      expect(src.outputs!.mode, 'return_code');
      expect(src.outputs!.map['success'], 'validated');
      expect(src.outputs!.defaultName, 'validation_failed');
      expect(src.outputs!.allChannelNames,
          {'validated', 'validation_failed'});
    });

    test('edges carry the channel name extracted from input refs', () {
      final result = parsePipelineYaml(_outputsYaml);
      final edges = result.state!.edges;
      final pass = edges.firstWhere((e) => e.target == 'pass-uuid');
      final fail = edges.firstWhere((e) => e.target == 'fail-uuid');
      expect(pass.outputChannel, 'validated');
      expect(pass.isDefault, isFalse);
      expect(fail.outputChannel, 'validation_failed');
      expect(fail.isDefault, isTrue,
          reason:
              "edge consuming source's outputs.default channel must be marked dashed");
    });

    test('node without outputs renders implicit unlabelled edge', () {
      // _validYaml has start -> build with `input: start.output` and no
      // outputs block on start; the edge must report a null channel so
      // the canvas renders it without a label, matching pre-REQ-UI-023
      // behaviour.
      final result = parsePipelineYaml(_validYaml);
      final edge = result.state!.edges
          .firstWhere((e) => e.source == 'start' && e.target == 'build');
      expect(edge.outputChannel, isNull);
      expect(edge.isDefault, isFalse);
    });

    test('round-trips outputs block through serialization', () {
      final parsed = parsePipelineYaml(_outputsYaml);
      final yaml = serializePipelineYaml(parsed.state!);
      // Sanity: the emitted YAML uses block style for the nested map.
      expect(yaml, contains('outputs:'));
      expect(yaml, contains('mode: return_code'));
      expect(yaml, contains('map:'));
      expect(yaml, contains('success: validated'));
      expect(yaml, contains('default: validation_failed'));
      final reparsed = parsePipelineYaml(yaml);
      expect(reparsed.isSuccess, isTrue, reason: reparsed.error);
      final src =
          reparsed.state!.nodes.firstWhere((n) => n.id == 'src-uuid');
      expect(src.outputs, isNotNull);
      expect(src.outputs!.mode, 'return_code');
      expect(src.outputs!.map, {'success': 'validated'});
      expect(src.outputs!.defaultName, 'validation_failed');
    });

    test('REQ-PIPELINE-132: a pre-rename router opens and saves as agent_router',
        () {
      const yaml = '''
pipeline:
  id: router
  nodes:
    gate:
      uuid: g
      type: logic
      contract: evaluate-gate
      additional_context: Is it safe?
''';
      final state = parsePipelineYaml(yaml).state!;
      expect(state.nodes.single.type, DagNodeKind.agentRouter);
      final saved = (loadYaml(serializePipelineYaml(state)) as Map)['pipeline']
          ['nodes']['gate'] as Map;
      expect(saved['type'], 'agent_router');
      expect(saved['contract'], 'evaluate-gate');
      expect(saved['additional_context'], 'Is it safe?');
    });

    group('REQ-UI-139 AC-002: a file that declares script_with_context', () {
      const yaml = '''
pipeline:
  id: swc

  nodes:
    begin:
      uuid: b
      name: Begin
      type: start
      run_lane: main
    s:
      uuid: s
      name: S
      type: script_with_context
      script: reference:pipelines/old.prompt.txt
      model: fast
      additional_context: original context
      cache_ttl: 1h
      input:
        upstream_output: "\${nodes.begin.output}"
      outputs:
        mode: stdout
        map:
          "yes": accepted
        default: rejected
''';
      EditorNode legacyNode() =>
          parsePipelineYaml(yaml).state!.nodes.firstWhere((n) => n.id == 's');
      Map<String, dynamic> nodeBody(String text) => Map<String, dynamic>.from(
          (loadYaml(text) as Map)['pipeline']['nodes']['s'] as Map);

      test('opens as an agent node that remembers the declared type', () {
        final node = legacyNode();
        expect(node.type, DagNodeKind.agent);
        expect(node.removedType, 'script_with_context');
        expect(node.script, 'reference:pipelines/old.prompt.txt');
      });

      test('opening and saving keeps every key of the node', () {
        final parsed = parsePipelineYaml(yaml);
        expect(parsed.migrated, isFalse);
        expect(
          jsonEncode(nodeBody(serializePipelineYaml(parsed.state!))),
          jsonEncode(
            {
              for (final key in [
                'uuid',
                'type',
                'name',
                'script',
                'model',
                'additional_context',
                'input',
                'outputs',
                'cache_ttl',
              ])
                key: nodeBody(yaml)[key],
            },
          ),
        );
      });

      test('replacing it moves the script file to prompt_file and keeps the '
          'rest', () {
        final before = legacyNode().toYamlMap();
        final after = legacyNode().withRemovedTypeReplaced().toYamlMap();
        expect(after['type'], 'agent');
        expect(after['prompt_file'], 'reference:pipelines/old.prompt.txt');
        expect(after.containsKey('script'), isFalse);
        for (final key in before.keys) {
          if (key == 'type' || key == 'script') continue;
          expect('${after[key]}', '${before[key]}', reason: key);
        }
      });
    });

    // REQ-UI-023 feedback Bug #6: numeric-looking output map keys must
    // round-trip as strings. Without the YAML serializer's `_yamlKey`
    // helper the round-trip emits `0: validated` (unquoted), which the
    // Python YAML loader re-types to `int 0` — and
    // `runner._match_return_code` skips non-string keys, so the
    // integer-literal branch never fires.
    test(
      'numeric outputs.map keys are quoted on serialize so the engine keeps them as strings',
      () {
        const yaml = '''
pipeline:
  id: numeric-output-keys
  nodes:
    src-uuid:
      uuid: src-uuid
      name: 'Script #1'
      type: script
      script: x.sh
      outputs:
        mode: return_code
        map:
          "0": validated
        default: validation_failed
''';
        final parsed = parsePipelineYaml(yaml);
        expect(parsed.isSuccess, isTrue, reason: parsed.error);
        final out = serializePipelineYaml(parsed.state!);
        expect(out, contains("'0': validated"));
        expect(out, isNot(contains('\n          0: validated')));
      },
    );
  });

  _reqUi077Group();
}

// REQ-UI-077: opening a pipeline never rewrites it. Every pipeline the platform
// ships carries `uuid:` on each node and `name:` on none -- the pipeline schema
// documents node `name:` as omitted when equal to its default. That shape is
// canonical, not legacy, and must not mark a pipeline as needing migration.
// REQ-UI-077 bug-002: the number of genuine pipeline files the platform ships
// today (every `*.yaml` under `packs/`, `packs-dist/` and `demo/pipelines/`
// whose path contains `pipelines/`, excluding the `/tests/` scenario scripts).
// Asserted as a floor so the corpus can grow but never silently shrink.
const _shippedPipelineCorpusSize = 85;

const _canonicalNoNamesYaml = '''
pipeline:
  id: canonical-pipeline
  next_node_index: 3

  nodes:
    begin:
      uuid: 6f1c0f5e-1a2b-4c3d-8e9f-0a1b2c3d4e5f
      type: start
      run_lane: main
    describe:
      uuid: 7a2d1e6f-2b3c-4d4e-9f0a-1b2c3d4e5f60
      type: agent
      contract: describe
      input:
        upstream_output: "\${nodes.begin.output}"
    review:
      uuid: 8b3e2f70-3c4d-4e5f-8a1b-2c3d4e5f6071
      type: script
      script: review.sh
      interactive: true
      input:
        upstream_output: "\${nodes.describe.output}"
''';

void _reqUi077Group() {
  group('REQ-UI-077: opening a pipeline never rewrites it', () {
    // AC-002 / AC-004: the shape the platform actually ships -- uuid on every
    // node, name on none. The pre-existing no-migration fixtures all hand-write
    // both fields on every node, which is why no test could observe the defect.
    test('AC-002: uuid on every node and name on none is not a migration', () {
      final result = parsePipelineYaml(_canonicalNoNamesYaml);

      expect(result.isSuccess, isTrue, reason: result.error);
      expect(result.migrated, isFalse,
          reason: 'omitting an omit-if-default field is canonical, not legacy');
    });

    test('AC-002: a canonical node still resolves a display name', () {
      final result = parsePipelineYaml(_canonicalNoNamesYaml);

      final byMapKey = {for (final n in result.state!.nodes) n.mapKey: n};
      expect(byMapKey['begin']!.displayName, 'begin');
      expect(byMapKey['describe']!.displayName, 'describe');
      expect(byMapKey['review']!.displayName, 'review');
    });

    // Open-question resolution: a name the loader synthesised was never
    // authored, so a save must not write it back -- otherwise the defect is
    // merely displaced from open-time to save-time.
    test('serializing a canonical pipeline preserves the omit-if-default form',
        () {
      final result = parsePipelineYaml(_canonicalNoNamesYaml);

      final out = serializePipelineYaml(result.state!);

      expect(out, isNot(contains('name:')),
          reason: 'a synthesised name is display-only and never serialised');
      expect(out, contains('uuid: 6f1c0f5e-1a2b-4c3d-8e9f-0a1b2c3d4e5f'));
      // Re-parsing the saved form is still canonical: no migration on reopen.
      final reopened = parsePipelineYaml(out);
      expect(reopened.isSuccess, isTrue, reason: reopened.error);
      expect(reopened.migrated, isFalse);
    });

    test('an authored name is still emitted on save', () {
      final result = parsePipelineYaml(_namedNodeYaml);

      final out = serializePipelineYaml(result.state!);

      expect(out, contains('name: My Start Node'),
          reason: 'the author wrote this name; it must survive a round-trip');
      expect(out, isNot(contains('name: def-uuid-002')),
          reason: 'the sibling name was synthesised, not authored');
    });

    // AC-003: this requirement narrows what counts as legacy, not what
    // migration does. A node lacking `uuid:` is still legacy, and its
    // synthesised name is still persisted with the generated uuid.
    test('AC-003: a node lacking uuid is still legacy and still migrates', () {
      final result = parsePipelineYaml(_legacyYaml);

      expect(result.migrated, isTrue);
      final out = serializePipelineYaml(result.state!);
      expect(out, contains('name: start'),
          reason: 'REQ-UI-025 migration output is unchanged for legacy nodes');
    });

    // AC-001: the corpus check. Every pipeline the platform ships today must
    // parse as canonical, so opening any of them issues no write. Files are
    // read relative to the `ui/` package root (`Directory.current` during
    // `flutter test`), the same contract the REQ-UI-025 demo group relies on.
    test('AC-001: no shipped pipeline is treated as needing migration',
        skip: platformCorpusSkip, () {
      final roots = [
        Directory(platformCorpusPath('packs')),
        Directory(platformCorpusPath('packs-dist')),
        Directory(platformCorpusPath('demo/pipelines')),
      ].where((d) => d.existsSync());

      final shipped = [
        for (final root in roots)
          ...root
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.yaml'))
              .where((f) => f.path.contains('pipelines/'))
              // REQ-UI-077 bug-002: `demo/pipelines/development/tests/` holds
              // scenario scripts, not pipelines (no top-level `pipeline:`
              // key). Excluding them by construction keeps the corpus made of
              // files that must genuinely parse.
              .where((f) => !f.path.contains('/tests/')),
      ];

      // REQ-UI-077 bug-002: assert the corpus size so a glob that stops
      // matching cannot silently shrink the regression surface.
      expect(shipped.length, greaterThanOrEqualTo(_shippedPipelineCorpusSize),
          reason: 'the shipped-pipeline corpus shrank unexpectedly');

      // REQ-UI-077 bug-002: a file that fails to parse must fail the test
      // rather than dropping out of the corpus unnoticed.
      final unparseable = <String>[];
      final wouldRewrite = <String>[];
      for (final file in shipped) {
        final result = parsePipelineYaml(file.readAsStringSync());
        if (!result.isSuccess) {
          unparseable.add('${file.path}: ${result.error}');
          continue;
        }
        if (result.migrated) wouldRewrite.add(file.path);
      }

      expect(unparseable, isEmpty,
          reason: 'these shipped pipelines failed to parse: '
              '${unparseable.join(", ")}');
      expect(wouldRewrite, isEmpty,
          reason: 'opening these would rewrite them: ${wouldRewrite.join(", ")}');
    });
  });

  // REQ-EXTENSION-026: the node-level `retry:` block round-trips verbatim
  // and the object-form `input:` value (`{from, when}`) both derives the
  // canvas edge and preserves the `when` clause on save.
  group('REQ-EXTENSION-026 bounded retry and edge conditions', () {
    test('retry block round-trips through fromYamlEntry/toYamlMap', () {
      final node = EditorNode.fromYamlEntry('decide', {
        'type': 'agent',
        'contract': 'demo:decide',
        'retry': {
          'max_attempts': 2,
          'from': 'gather',
          'when': 'nodes.decide.status == "failure"',
        },
      });
      expect(node.retry, isNotNull);
      expect(node.retry!['max_attempts'], 2);
      expect(node.retry!['from'], 'gather');

      final yaml = node.toYamlMap();
      final retry = yaml['retry'] as Map<String, dynamic>;
      expect(retry['max_attempts'], 2);
      expect(retry['from'], 'gather');
      expect(retry['when'], 'nodes.decide.status == "failure"');
    });

    test('clearing retry via copyWith omits the key on save', () {
      final node = EditorNode.fromYamlEntry('decide', {
        'type': 'agent',
        'retry': {'max_attempts': 1, 'from': 'gather', 'when': 'x'},
      }).copyWith(retry: () => null);
      final yaml = node.toYamlMap();
      expect(yaml.containsKey('retry'), isFalse);
    });

    test('object-form input value derives the edge ref and preserves when',
        () {
      final node = EditorNode.fromYamlEntry('consume', {
        'type': 'agent',
        'input': {
          'upstream_output': {
            'from': r'${nodes.produce-uuid.result}',
            'when': 'nodes.produce.status == "success"',
          },
        },
      });
      // The edge ref is derived from `from` so the canvas can draw the edge.
      expect(node.input, 'produce-uuid.result');
      expect(node.inputMapParam, 'upstream_output');

      final yaml = node.toYamlMap();
      final block = yaml['input'] as Map<String, dynamic>;
      final entry = block['upstream_output'] as Map<String, dynamic>;
      expect(entry['from'], r'${nodes.produce-uuid.result}');
      expect(entry['when'], 'nodes.produce.status == "success"');
    });

    test('re-targeting an object-form input via copyWith syncs `from` only',
        () {
      final node = EditorNode.fromYamlEntry('consume', {
        'type': 'agent',
        'input': {
          'upstream_output': {
            'from': r'${nodes.produce-uuid.result}',
            'when': 'nodes.produce.status == "success"',
          },
        },
      }).copyWith(input: () => 'other-uuid.result');
      final yaml = node.toYamlMap();
      final block = yaml['input'] as Map<String, dynamic>;
      final entry = block['upstream_output'] as Map<String, dynamic>;
      expect(entry['from'], r'${nodes.other-uuid.result}');
      expect(entry['when'], 'nodes.produce.status == "success"');
    });
  });
}
