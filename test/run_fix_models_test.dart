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

import 'package:artalized_ui/src/editor/fix_helper_diff.dart';
import 'package:artalized_ui/src/models/run_fix.dart';
import 'package:flutter_test/flutter_test.dart';

// REQ-UI-134: the helper's documents, read from the frames a real server sent.

final _wire =
    jsonDecode(
          File(
            'integration_test/fixtures/run_fix_helper_wire.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Object? _gateOutput(String flow, [String frame = 'hitl_get_chunk']) {
  final chunk = (_wire[flow] as Map<String, dynamic>)[frame];
  final blocks = (chunk as Map<String, dynamic>)['content_blocks'] as List;
  return (blocks.single as Map<String, dynamic>)['in_band_output'];
}

Object? _runResult(String flow, String frame) {
  final reply = (_wire[flow] as Map<String, dynamic>)[frame];
  return ((reply as Map<String, dynamic>)['run']
      as Map<String, dynamic>)['result'];
}

String _wrapped(Map<String, dynamic> document) =>
    jsonEncode({'proposal': jsonEncode(document)});

const _diffRemedy = {'kind': 'diff', 'file': 'a.py', 'diff': '@@\n-a\n+b\n'};

void main() {
  test('the gate output really is JSON text inside JSON text', () {
    final outputs = jsonDecode(_gateOutput('diff')! as String);
    expect((outputs as Map<String, dynamic>).keys, ['proposal']);
    expect(outputs['proposal'], isA<String>());
  });

  test('a diff proposal is read whole and can be approved', () {
    final proposal = RunFixDocument.parseProposal(_gateOutput('diff'))!;
    final remedy = proposal.remedy! as RunFixDiffRemedy;

    expect(proposal.isFixProposed, isTrue);
    expect(proposal.cause, contains('deliberately broken marker'));
    expect(remedy.file, 'scripts/deploy.py');
    expect(remedy.diff, contains('+TARGET = "DEMO-FIXED"'));
    expect(remedy.proposedContent, contains('def main() -> int:'));
    expect(proposal.edited, isFalse);
    expect(proposal.canApprove, isTrue);
  });

  test('an edited proposal says so', () {
    final proposal = RunFixDocument.parseProposal(
      _gateOutput('diff', 'hitl_get_chunk_edited'),
    )!;

    expect(proposal.edited, isTrue);
    expect(
      (proposal.remedy! as RunFixDiffRemedy).diff,
      contains('+# edited by hand'),
    );
  });

  test('the result of an applied diff offers to continue', () {
    final result = RunFixDocument.parseResult(
      _runResult('diff', 'run_completed'),
    )!;

    expect(result.applied, isTrue);
    expect(result.file, 'scripts/deploy.py');
    expect(
      (result.followup! as RunFixContinue).expectedDifference,
      'scripts/deploy.py',
    );
  });

  test('corrected inputs offer a new run with them', () {
    final proposal = RunFixDocument.parseProposal(_gateOutput('inputs'))!;
    final result = RunFixDocument.parseResult(
      _runResult('inputs', 'run_ended'),
    )!;

    expect((proposal.remedy! as RunFixInputsRemedy).inputs, {'count': '3'});
    expect(proposal.canApprove, isTrue);
    expect(result.applied, isFalse);
    final followup = result.followup! as RunFixNewTrigger;
    expect(followup.pipelineConfig, '.artalized/pipelines/inputs.yaml');
    expect(followup.inputs, {'count': '3'});
  });

  test('a grant carries the owner\'s command', () {
    final proposal = RunFixDocument.parseProposal(_gateOutput('grant'))!;

    expect(
      (proposal.remedy! as RunFixGrantRemedy).command,
      'artalized pack grant --capability network --pack demo',
    );
    expect(proposal.canApprove, isTrue);
  });

  test('an explanation has no remedy and cannot be approved', () {
    final proposal = RunFixDocument.parseProposal(_gateOutput('explain'))!;

    expect(proposal.isFixProposed, isFalse);
    expect(proposal.cause, contains('external service'));
    expect(proposal.remedy, isNull);
    expect(proposal.canApprove, isFalse);
  });

  test('a proposal that cannot be shown in full cannot be approved', () {
    final incomplete = <String, Map<String, dynamic>>{
      'no cause': {'label': 'fix_proposed', 'remedy': _diffRemedy},
      'no remedy': {'label': 'fix_proposed', 'cause': 'c'},
      'no diff text': {
        'label': 'fix_proposed',
        'cause': 'c',
        'remedy': {'kind': 'diff', 'file': 'a.py'},
      },
      'no input values': {
        'label': 'fix_proposed',
        'cause': 'c',
        'remedy': {'kind': 'inputs'},
      },
      'no command': {
        'label': 'fix_proposed',
        'cause': 'c',
        'remedy': {'kind': 'grant', 'capability': 'network', 'pack': 'demo'},
      },
      'unknown kind': {
        'label': 'fix_proposed',
        'cause': 'c',
        'remedy': {'kind': 'teleport'},
      },
    };
    for (final MapEntry(:key, :value) in incomplete.entries) {
      final proposal = RunFixDocument.parseProposal(_wrapped(value));
      expect(proposal, isNotNull, reason: key);
      expect(proposal!.canApprove, isFalse, reason: key);
    }
  });

  test('unreadable output is no proposal', () {
    for (final source in [
      null,
      '',
      'not json',
      '[]',
      '{"proposal": "not json"}',
      '{"proposal": 3}',
      '{"something": "else"}',
    ]) {
      expect(RunFixDocument.parseProposal(source), isNull, reason: '$source');
    }
  });

  test('a removed line that starts with dashes stays in the shown diff', () {
    expect(
      parseUnifiedDiff(
        '--- a/q.sql\n+++ b/q.sql\n@@ -1 +1 @@\n--- old\n+++ x\n',
      ),
      const [
        DiffLine(DiffLineKind.hunk, '@@ -1 +1 @@'),
        DiffLine(DiffLineKind.removed, '-- old'),
        DiffLine(DiffLineKind.added, '++ x'),
      ],
    );
  });
}
