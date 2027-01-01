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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// The fixture from `test-plan.md`: start -> build -> review -> deploy, plus
// two pipeline variables. Editing `review` should offer `start` and `build`
// (not itself, not its descendant `deploy`) plus both variables.
const _startId = '11111111-aaaa-4aaa-8aaa-111111111111';
const _buildId = '22222222-bbbb-4bbb-8bbb-222222222222';
const _reviewId = '33333333-cccc-4ccc-8ccc-333333333333';
const _deployId = '44444444-dddd-4ddd-8ddd-444444444444';

List<EditorNode> _fixtureNodes() => const [
      EditorNode(id: _startId, mapKey: 'start', type: DagNodeKind.start),
      EditorNode(
        id: _buildId,
        mapKey: 'build',
        type: DagNodeKind.script,
        outputs: ScriptOutputs(
          mode: 'return_code',
          map: {'0': 'artifact'},
          defaultName: 'artifact',
        ),
      ),
      EditorNode(id: _reviewId, mapKey: 'review', type: DagNodeKind.agent),
      EditorNode(id: _deployId, mapKey: 'deploy', type: DagNodeKind.script),
    ];

List<EditorEdge> _fixtureEdges() => const [
      EditorEdge(source: _startId, target: _buildId),
      EditorEdge(source: _buildId, target: _reviewId),
      EditorEdge(source: _reviewId, target: _deployId),
    ];

Map<String, dynamic> _fixtureVariables() => const {
      'target_branch': 'main',
      'release_tag': 'v1',
    };

void main() {
  group('descendantNodeIds', () {
    test('returns every transitive target on a chain, excluding the node itself', () {
      final descendants = descendantNodeIds(_buildId, _fixtureEdges());
      expect(descendants, {_reviewId, _deployId});
      expect(descendants, isNot(contains(_buildId)));
    });

    test('leaf node has no descendants', () {
      expect(descendantNodeIds(_deployId, _fixtureEdges()), isEmpty);
    });

    test('terminates and excludes the node itself on a cyclic edge set', () {
      const a = 'a', b = 'b', c = 'c';
      final edges = const [
        EditorEdge(source: a, target: b),
        EditorEdge(source: b, target: c),
        EditorEdge(source: c, target: a),
      ];
      final descendants = descendantNodeIds(a, edges);
      expect(descendants, {b, c});
      expect(descendants, isNot(contains(a)));
    });
  });

  group('buildReferenceSuggestions', () {
    test('excludes the edited node and its descendants; includes variables', () {
      final suggestions = buildReferenceSuggestions(
        editedNodeId: _reviewId,
        nodes: _fixtureNodes(),
        edges: _fixtureEdges(),
        variables: _fixtureVariables(),
      );

      expect(
        suggestions.map((s) => s.display).toList(),
        [
          r'${nodes.build.artifact}',
          r'${nodes.start.output}',
          r'${pipeline.release_tag}',
          r'${pipeline.target_branch}',
        ],
      );
    });

    test('no self-reference when a node has no descendants and no siblings excluded', () {
      final suggestions = buildReferenceSuggestions(
        editedNodeId: _buildId,
        nodes: _fixtureNodes(),
        edges: _fixtureEdges(),
      );
      expect(suggestions.any((s) => s.nodeId == 'build'), isFalse);
      expect(suggestions.map((s) => s.nodeId), ['start']);
    });

    test('a node with a routing outputs block yields one suggestion per channel plus the default', () {
      final suggestions = buildReferenceSuggestions(
        editedNodeId: _deployId,
        nodes: _fixtureNodes(),
        edges: _fixtureEdges(),
      );
      final buildChannels = suggestions
          .where((s) => s.nodeId == 'build')
          .map((s) => s.channel)
          .toList();
      // map: {'0': 'artifact'}, defaultName: 'artifact' -> declaredNames =
      // {'artifact'}, allChannelNames = {'artifact'} (defaultName already a
      // declared name, deduplicated by the Set).
      expect(buildChannels, ['artifact']);
    });

    test('a node with no outputs block yields exactly the implicit output channel', () {
      final suggestions = buildReferenceSuggestions(
        editedNodeId: _deployId,
        nodes: _fixtureNodes(),
        edges: _fixtureEdges(),
      );
      final startChannels =
          suggestions.where((s) => s.nodeId == 'start').map((s) => s.channel);
      expect(startChannels, ['output']);
    });

    test(r'variables and inputs both render as ${pipeline.<name>}, de-duplicated by name', () {
      final suggestions = buildReferenceSuggestions(
        editedNodeId: _reviewId,
        nodes: _fixtureNodes(),
        edges: _fixtureEdges(),
        variables: const {'scope': 'prod'},
        pipelineInputs: const {'scope': 'ignored', 'run_id': 'ignored'},
      );
      final variableSuggestions =
          suggestions.where((s) => s.kind == ReferenceKind.pipelineVariable);
      expect(
        variableSuggestions.map((s) => s.display).toList(),
        [r'${pipeline.run_id}', r'${pipeline.scope}'],
      );
    });

    test('ReferenceSuggestion equality allows Set comparison', () {
      const a = ReferenceSuggestion(
        kind: ReferenceKind.nodeOutput,
        nodeId: 'build',
        channel: 'output',
      );
      const b = ReferenceSuggestion(
        kind: ReferenceKind.nodeOutput,
        nodeId: 'build',
        channel: 'output',
      );
      expect(a, b);
      expect({a}, {b});
    });

    test(
      'bug-002: excludes a node reachable only through a prompt/additional_context '
      'reference, with no canvas edge backing it',
      () {
        // build has no Input/merge edge into review, but review's prompt
        // references build's output directly -- the engine's own
        // `_build_adjacency` would treat that as an edge, and offering
        // `build` back to `review`'s editor would let the user create the
        // cycle build -> review -> build that `validate_pipeline_startup`
        // rejects at engine startup.
        final nodes = [
          _fixtureNodes()[0],
          _fixtureNodes()[1],
          const EditorNode(
            id: _reviewId,
            mapKey: 'review',
            type: DagNodeKind.agent,
            prompt: r'Summarize ${nodes.build.artifact} for release notes.',
          ),
          _fixtureNodes()[3],
        ];
        // No canvas edge start->build->review->deploy here: only the
        // prompt-derived reference from build into review.
        final edges = const <EditorEdge>[
          EditorEdge(source: _startId, target: _buildId),
          EditorEdge(source: _reviewId, target: _deployId),
        ];

        final descendantsOfBuild = descendantNodeIds(_buildId, edges);
        expect(descendantsOfBuild, isNot(contains(_reviewId)));

        final suggestions = buildReferenceSuggestions(
          editedNodeId: _buildId,
          nodes: nodes,
          edges: edges,
        );
        expect(suggestions.any((s) => s.nodeId == 'review'), isFalse);
      },
    );

    test(
      'bug-002: the same exclusion applies when the reference is inside additionalContext',
      () {
        final nodes = [
          _fixtureNodes()[0],
          _fixtureNodes()[1],
          const EditorNode(
            id: _reviewId,
            mapKey: 'review',
            type: DagNodeKind.agent,
            additionalContext: r'Prior artifact: ${nodes.build.artifact}',
          ),
          _fixtureNodes()[3],
        ];
        final edges = const <EditorEdge>[
          EditorEdge(source: _startId, target: _buildId),
          EditorEdge(source: _reviewId, target: _deployId),
        ];

        final suggestions = buildReferenceSuggestions(
          editedNodeId: _buildId,
          nodes: nodes,
          edges: edges,
        );
        expect(suggestions.any((s) => s.nodeId == 'review'), isFalse);
      },
    );

    test('bareForm is the unwrapped node form and the wrapped variable form', () {
      const nodeSuggestion = ReferenceSuggestion(
        kind: ReferenceKind.nodeOutput,
        nodeId: 'build',
        channel: 'output',
      );
      const variableSuggestion = ReferenceSuggestion(
        kind: ReferenceKind.pipelineVariable,
        variableName: 'scope',
      );
      expect(nodeSuggestion.bareForm, 'build.output');
      expect(variableSuggestion.bareForm, r'${pipeline.scope}');
    });
  });

  group('filterReferenceSuggestions', () {
    final suggestions = buildReferenceSuggestions(
      editedNodeId: _reviewId,
      nodes: _fixtureNodes(),
      edges: _fixtureEdges(),
      variables: _fixtureVariables(),
    );

    test('empty query returns everything unfiltered', () {
      expect(filterReferenceSuggestions(suggestions, ''), suggestions);
      expect(filterReferenceSuggestions(suggestions, '   '), suggestions);
    });

    test('case-insensitive contains filtering', () {
      final filtered = filterReferenceSuggestions(suggestions, 'NODES.BU');
      expect(filtered.map((s) => s.display), [r'${nodes.build.artifact}']);
    });

    test('a query matching nothing returns an empty list', () {
      expect(filterReferenceSuggestions(suggestions, 'zzz'), isEmpty);
    });
  });

  group('referenceTokenAtCaret', () {
    test('returns null in plain prose with no token', () {
      expect(referenceTokenAtCaret('deploy the build now', 10), isNull);
    });

    test('returns null when the caret sits after a closed token', () {
      expect(
        referenceTokenAtCaret(r'see ${nodes.build.output} above', 30),
        isNull,
      );
    });

    test('returns the right span mid-token', () {
      final span = referenceTokenAtCaret(r'run ${nodes.bu', 14);
      expect(span, isNotNull);
      expect(span!.start, 4);
      expect(span.end, 14);
      expect(span.query, 'nodes.bu');
    });

    test('returns null when the caret sits between an unopened \$ and {', () {
      // Caret is positioned right after '$' and right before '{' -- the
      // token has not actually opened from the caret's perspective yet.
      expect(referenceTokenAtCaret(r'run ${', 5), isNull);
    });

    test('returns null when the caret follows a lone, unfollowed \$', () {
      expect(referenceTokenAtCaret(r'run $', 5), isNull);
    });
  });

  group('insertInlineReference', () {
    const suggestion = ReferenceSuggestion(
      kind: ReferenceKind.nodeOutput,
      nodeId: 'build',
      channel: 'artifact',
    );

    test('replaces the partial token, leaving surrounding prose byte-identical', () {
      final result = insertInlineReference(r'run ${nodes.bu and continue', 14, suggestion);
      expect(result.text, r'run ${nodes.build.artifact} and continue');
      expect(result.caret, 27);
    });

    test('inserts at the caret when there is no partial token', () {
      final result = insertInlineReference('run  and continue', 4, suggestion);
      expect(result.text, r'run ${nodes.build.artifact} and continue');
      expect(result.caret, 27);
    });
  });
}
