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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/platform_corpus.dart';

void main() {
  group('PipelineLaunchSummary.fromYaml leading-comment extraction', () {
    test('extracts a leading comment block, stripping "# " and joining with '
        'newlines', () {
      const yaml = '''
# First line.
# Second line.
pipeline:
  id: p
  nodes:
    begin:
      type: start
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.summary, 'First line.\nSecond line.');
    });

    test('is empty when the file opens with no comment block', () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    begin:
      type: start
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.summary, isEmpty);
    });

    test('a blank line inside the leading block does not terminate it', () {
      const yaml = '''
# First paragraph.

# Second paragraph, after a blank line.
pipeline:
  id: p
  nodes:
    begin:
      type: start
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(
        summary.summary,
        'First paragraph.\nSecond paragraph, after a blank line.',
      );
    });

    test('a "#" with no trailing space keeps its content verbatim', () {
      const yaml = '''
#No space after hash.
pipeline:
  id: p
  nodes:
    begin:
      type: start
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.summary, 'No space after hash.');
    });
  });

  group('PipelineLaunchSummary.fromYaml node count and interactivity', () {
    test('demo/pipelines/agent-dialogue.yaml: 2 nodes, start + interactive '
        'agent, runLane main', skip: platformCorpusSkip, () {
      final file = File(platformCorpusPath('demo/pipelines/agent-dialogue.yaml'));
      expect(file.existsSync(), isTrue,
          reason: 'demo fixture required at ${file.path}');
      final summary = PipelineLaunchSummary.fromYaml(file.readAsStringSync());

      expect(summary.nodeCount, 2);
      expect(summary.isInteractive, isTrue);
      expect(summary.runLane, 'main');
      expect(summary.topology, isNotNull);
      expect(summary.topology!.nodes, hasLength(2));
      expect(summary.topology!.edges, hasLength(1));
    });

    test('a non-interactive pipeline reports isInteractive == false', () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    begin:
      type: start
    step:
      type: script
      script: run.sh
      input: begin.output
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.nodeCount, 2);
      expect(summary.isInteractive, isFalse);
    });

    test('a review node counts as interactive', () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    begin:
      type: start
    gate:
      type: review
      input: begin.output
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.isInteractive, isTrue);
    });

    test('a start node declaring a non-main run_lane surfaces it verbatim',
        () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    begin:
      type: start
      run_lane: release
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.runLane, 'release');
    });

    test('a pipeline with no start node falls back to run lane main', () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    step:
      type: script
      script: run.sh
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.runLane, 'main');
    });
  });

  group('PipelineLaunchSummary.fromYaml generated-summary fallback', () {
    test('names node count, distinct node kinds and binding profile', () {
      const yaml = '''
pipeline:
  id: p
  binding_profile: mock
  nodes:
    begin:
      type: start
    step:
      type: agent
      contract: reviewer
      input: begin.output
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(
        summary.generatedSummary,
        '2 nodes (start, agent) · binding profile: mock',
      );
    });

    test('defaults the binding profile to "default" when undeclared', () {
      const yaml = '''
pipeline:
  id: p
  nodes:
    begin:
      type: start
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(
        summary.generatedSummary,
        '1 node (start) · binding profile: default',
      );
    });
  });

  group('PipelineLaunchSummary.fromYaml malformed YAML degrades', () {
    test('a parse failure yields nodeCount 0, topology null, and the raw '
        'comment block still populated', () {
      const yaml = '''
# A pipeline that never gets past the parser.
pipeline:
  id: p
  nodes:
    begin:
      type: hitl
''';
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.nodeCount, 0);
      expect(summary.topology, isNull);
      expect(summary.summary, 'A pipeline that never gets past the parser.');
    });

    test('unparsable YAML syntax degrades rather than throwing', () {
      const yaml = '''
# Broken YAML.
pipeline: [this is not, a valid: map
''';
      expect(
        () => PipelineLaunchSummary.fromYaml(yaml),
        returnsNormally,
      );
      final summary = PipelineLaunchSummary.fromYaml(yaml);
      expect(summary.nodeCount, 0);
      expect(summary.topology, isNull);
      expect(summary.summary, 'Broken YAML.');
    });
  });
}
