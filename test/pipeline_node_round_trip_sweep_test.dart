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

import 'dart:io';

import 'package:artalized_ui/src/editor/pipeline_yaml_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';
import 'support/platform_corpus.dart';

// REQ-BUG-005 AC-004: every shipped pipeline (discovered from the tree, not
// a hand-maintained list) round-trips through the editor's parse+serialize
// path without losing or changing any node-level key.
//
// This intentionally compares the round-tripped YAML against the ORIGINAL
// source file, not against a second round-trip cycle. A key that is dropped
// on the very first parse stays consistently absent on every later cycle, so
// comparing two round-trips to each other would never have caught this bug
// (both are already lossy in exactly the same way) -- comparing against the
// untouched original is the only comparison that actually exercises the
// "does the editor lose data" property AC-004 asks for.
//
// Only ADDITIONS are tolerated (e.g. a default `name:` assigned to a node
// that had none, or `next_node_index:` at the pipeline level): the assertion
// is "every key present in the original node also survives with an equal
// value", never "no key was added" -- so no allowlist of expected additions
// is required.
void main() {
  final pipelineFiles = _discoverShippedPipelines();

  test('shipped pipeline tree is discoverable (sweep sanity check)',
      skip: platformCorpusSkip, () {
    expect(
      pipelineFiles,
      isNotEmpty,
      reason: 'no *.yaml files found under demo/pipelines or '
          'packs/*/pipelines of the platform corpus at $platformCorpusRoot '
          '(set $platformCorpusVariable, see test/support/platform_corpus.dart)',
    );
  });

  for (final file in pipelineFiles) {
    test('${file.path}: node keys survive parse + serialize', () {
      final originalText = file.readAsStringSync();
      final originalDoc = loadYaml(originalText);
      expect(originalDoc, isA<Map>(), reason: '${file.path}: not a YAML map');
      final originalPipeline = (originalDoc as Map)['pipeline'];
      expect(
        originalPipeline,
        isA<Map>(),
        reason: '${file.path}: missing top-level `pipeline:` key',
      );
      final originalNodes = (originalPipeline as Map)['nodes'];
      expect(
        originalNodes,
        isA<Map>(),
        reason: '${file.path}: missing `pipeline.nodes`',
      );

      final parsed = parsePipelineYaml(originalText);
      expect(
        parsed.isSuccess,
        isTrue,
        reason: '${file.path} failed to parse: ${parsed.error}',
      );

      final roundTrippedYaml = serializePipelineYaml(parsed.state!);
      final roundTrippedDoc = loadYaml(roundTrippedYaml);
      final roundTrippedNodes =
          ((roundTrippedDoc as Map)['pipeline'] as Map)['nodes'] as Map;

      for (final nodeEntry in (originalNodes as Map).entries) {
        final nodeKey = nodeEntry.key.toString();
        final originalNode = nodeEntry.value;
        if (originalNode is! Map) continue;
        final roundTrippedNode = roundTrippedNodes[nodeKey];
        expect(
          roundTrippedNode,
          isA<Map>(),
          reason: '${file.path}: node "$nodeKey" disappeared on round-trip',
        );
        for (final propEntry in originalNode.entries) {
          final key = propEntry.key.toString();
          final originalValue = propEntry.value;
          final roundTrippedValue = (roundTrippedNode as Map)[key];
          expect(
            (roundTrippedNode).containsKey(key),
            isTrue,
            reason: '${file.path} node "$nodeKey": key "$key" was silently '
                'dropped on round-trip (value was: $originalValue)',
          );
          expect(
            _deepEquals(roundTrippedValue, originalValue),
            isTrue,
            reason: '${file.path} node "$nodeKey": key "$key" changed value '
                'on round-trip (original: $originalValue, round-tripped: '
                '$roundTrippedValue)',
          );
        }
      }
    });
  }

  // REQ-PIPELINE-108 AC-003: the node-level `side_effects` field (`none`,
  // `workspace`, `external`) survives load and save, including when the node
  // is edited elsewhere -- the editor's verbatim-extras carry holds it.
  group('REQ-PIPELINE-108: side_effects survives the editor round-trip', () {
    const sideEffectsYaml = '''
pipeline:
  id: replay-side-effects
  nodes:
    check:
      uuid: check
      name: 'Check #1'
      type: script
      script: check.sh
      side_effects: none
    write:
      uuid: write
      name: 'Write #2'
      type: script
      script: write.sh
      side_effects: workspace
    draft:
      uuid: draft
      name: 'Draft #3'
      type: agent
      prompt: Draft it.
      side_effects: external
''';

    test('each declared value is written back unchanged', () {
      final parsed = parsePipelineYaml(sideEffectsYaml);
      expect(parsed.isSuccess, isTrue, reason: parsed.error);

      final nodes = (loadYaml(serializePipelineYaml(parsed.state!))
          as Map)['pipeline']['nodes'] as Map;

      expect(nodes['check']['side_effects'], 'none');
      expect(nodes['write']['side_effects'], 'workspace');
      expect(nodes['draft']['side_effects'], 'external');
    });

    test('editing another field of the node keeps side_effects', () {
      final parsed = parsePipelineYaml(sideEffectsYaml);
      final draft = parsed.state!.nodes.firstWhere((n) => n.id == 'draft');

      final edited = draft.copyWith(prompt: () => 'Draft it better.');
      final yamlMap = edited.toYamlMap();

      expect(yamlMap['prompt'], 'Draft it better.');
      expect(yamlMap['side_effects'], 'external');
    });

    test('a node that omits side_effects gains none on save', () {
      final parsed = parsePipelineYaml('''
pipeline:
  id: replay-omitted
  nodes:
    only:
      uuid: only
      name: 'Only #1'
      type: script
      script: only.sh
''');

      final nodes = (loadYaml(serializePipelineYaml(parsed.state!))
          as Map)['pipeline']['nodes'] as Map;

      expect(nodes['only'].containsKey('side_effects'), isFalse,
          reason: 'omitting it means external to the engine; the editor must '
              'not invent a value');
    });
  });

  // REQ-UI-067 Task 02: a single-entry `input:` map whose lone value is a
  // full `${...}` expression token that isn't a `${nodes....}` reference
  // (e.g. `${pipeline.scope}`) has no upstream NODE to draw a canvas edge
  // from, so it used to fall into the REQ-BUG-005 verbatim-preserve branch
  // with [EditorNode.input] left null -- the Input field rendered empty, and
  // any edit typed into it was silently dropped on save (the block was
  // re-emitted from [inputBlock] verbatim, untouched by the edit). This
  // repairs both ends of that round-trip.
  group('REQ-UI-067 Task 02: single-entry \${pipeline.*} input round-trip', () {
    const pipelineScopeYaml = '''
pipeline:
  id: scoped-review
  nodes:
    assess:
      uuid: assess
      name: 'Assess #1'
      type: script
      script: review_scope.py
      input:
        upstream_output: "\${pipeline.scope}"
''';

    test(
      '(a) single-entry \${pipeline.scope} map round-trips byte-identically, '
      'preserving its original param key',
      () {
        final parsed = parsePipelineYaml(pipelineScopeYaml);
        expect(parsed.isSuccess, isTrue, reason: parsed.error);
        final yaml = serializePipelineYaml(parsed.state!);
        expect(
          yaml,
          contains('upstream_output: \${pipeline.scope}'),
          reason: 'param key and value round-trip verbatim, unwrapped',
        );
        expect(
          yaml,
          isNot(contains('\${nodes.\${pipeline.scope}}')),
          reason: 'must never double-wrap the already-wrapped expression',
        );
      },
    );

    test(
      '(b) the Input field value is \${pipeline.scope}, not empty',
      () {
        final parsed = parsePipelineYaml(pipelineScopeYaml);
        expect(parsed.isSuccess, isTrue, reason: parsed.error);
        final assess = parsed.state!.nodes.firstWhere((n) => n.id == 'assess');
        expect(assess.input, r'${pipeline.scope}');
        expect(assess.inputMapParam, 'upstream_output');
        expect(
          assess.inputBlock,
          isNull,
          reason: 'round-trips through inputMapParam/input, not verbatim '
              'block preservation',
        );
      },
    );

    test(
      '(c) editing the field to \${pipeline.other} is serialized (the '
      'previous silent-drop regression)',
      () {
        final parsed = parsePipelineYaml(pipelineScopeYaml);
        final assess = parsed.state!.nodes.firstWhere((n) => n.id == 'assess');
        final edited = assess.copyWith(input: () => r'${pipeline.other}');
        final yamlMap = edited.toYamlMap();
        final inputBlock = yamlMap['input'] as Map<String, dynamic>;
        expect(inputBlock.keys.toList(), ['upstream_output'],
            reason: 'param key preserved; no extra keys injected');
        expect(inputBlock['upstream_output'], r'${pipeline.other}',
            reason: 'edited value is serialized, not silently dropped');
      },
    );

    test(
      '(d) a multi-entry input: block with a \${pipeline.*} secondary param '
      'is unchanged from today\'s behaviour',
      () {
        const multiEntryYaml = '''
pipeline:
  id: multi-entry-pipeline-scope
  nodes:
    src:
      uuid: src
      name: 'Start #1'
      type: start
      run_lane: main
    sink:
      uuid: sink
      name: 'Script #2'
      type: script
      script: run.sh
      input:
        primary: \${nodes.src.output}
        secondary: \${pipeline.scope}
''';
        final parsed = parsePipelineYaml(multiEntryYaml);
        expect(parsed.isSuccess, isTrue, reason: parsed.error);
        final sink = parsed.state!.nodes.firstWhere((n) => n.id == 'sink');
        // Today's REQ-BUG-005 behaviour, unchanged: the primary param (the
        // one `${nodes....}` entry) drives the canvas edge and Input field;
        // the whole block is preserved verbatim so the secondary
        // `${pipeline.*}` param survives untouched.
        expect(sink.inputMapParam, 'primary');
        expect(sink.input, 'src.output');
        expect(sink.inputBlock, isNotNull,
            reason: 'multi-entry map must still populate inputBlock');
        expect(sink.inputBlock!['secondary'], r'${pipeline.scope}');

        final yaml = serializePipelineYaml(parsed.state!);
        expect(yaml, contains('primary: \${nodes.src.output}'));
        expect(yaml, contains('secondary: \${pipeline.scope}'));
      },
    );
  });

  group('an input that is a sentence with a node reference in it', () {
    String pipeline(String input) => """
pipeline:
  id: sentence
  nodes:
    total:
      uuid: aaaa
      type: script
      script: total.sh
    other:
      uuid: bbbb
      type: script
      script: other.sh
    summary:
      uuid: cccc
      type: agent
      prompt: Sum up.
      input:
$input
""";
    Map savedInput(String source, {String? Function()? newInput}) {
      final state = parsePipelineYaml(source).state!;
      final nodes = [
        for (final node in state.nodes)
          node.id == 'cccc' && newInput != null
              ? node.copyWith(input: newInput)
              : node,
      ];
      final saved = loadYaml(serializePipelineYaml(state.copyWith(nodes: nodes)));
      return ((saved as Map)['pipeline']['nodes']['summary'] as Map)['input']
              as Map? ??
          {};
    }

    const sentence = r'        text: "The total is ${nodes.total.output}."';

    test('keeps its words on save', () {
      expect(savedInput(pipeline(sentence)), {
        'text': r'The total is ${nodes.total.output}.',
      });
    });

    test('keeps its words beside another input and in the object form', () {
      expect(
        savedInput(pipeline('$sentence\n        mode: short'))['text'],
        r'The total is ${nodes.total.output}.',
      );
      expect(
        savedInput(
          pipeline(
            '        text:\n'
            r'          from: "See ${nodes.total.output}, ${nodes.other.output}"'
            '\n          when: "true"',
          ),
        )['text']['from'],
        r'See ${nodes.total.output}, ${nodes.other.output}',
      );
    });

    test('follows a new source in the editor', () {
      expect(
        savedInput(pipeline(sentence), newInput: () => 'bbbb.output'),
        {'text': r'The total is ${nodes.other.output}.'},
      );
    });

    test('goes away when the user clears the input', () {
      expect(savedInput(pipeline(sentence), newInput: () => null), isEmpty);
    });
  });
}

// Enumerates every `*.yaml` file under the platform corpus's `demo/pipelines/`
// and every `packs/<name>/pipelines/` directory (test/support/platform_corpus.dart). Filesystem discovery only -- no
// hand-maintained file list, per AC-004.
List<File> _discoverShippedPipelines() {
  final pipelineDirs = <Directory>[
    Directory(platformCorpusPath('demo/pipelines')),
    ..._packPipelineDirs(),
  ];
  final files = <File>[];
  for (final dir in pipelineDirs) {
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync()) {
      if (entity is File && entity.path.endsWith('.yaml')) {
        files.add(entity);
      }
    }
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

List<Directory> _packPipelineDirs() {
  final packsRoot = Directory(platformCorpusPath('packs'));
  if (!packsRoot.existsSync()) return [];
  return packsRoot
      .listSync()
      .whereType<Directory>()
      .map((packDir) => Directory('${packDir.path}/pipelines'))
      .where((pipelinesDir) => pipelinesDir.existsSync())
      .toList();
}

// Recursive structural equality over the plain-Dart/YamlMap/YamlList value
// trees `package:yaml`'s `loadYaml` produces. Hand-rolled rather than
// pulling in `package:collection` (a transitive-only dependency today) for
// `DeepCollectionEquality` -- `EditorPipelineState`/`ScriptOutputs` already
// follow the same hand-rolled-map-equality precedent elsewhere in this
// codebase.
bool _deepEquals(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
