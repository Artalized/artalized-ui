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

import 'support/audit_fakes.dart';

// REQ-UI-138: the pipeline audit and deep audit replies parse from the server's
// own wire shapes, and a deep verdict stands only for the current definition.

const _prefix = 'reference:pipelines/subject.yaml/';
const _draft = '${_prefix}draft';
const _check = '${_prefix}check';
const _report = '${_prefix}report';
const _archive = '${_prefix}archive';

/// The fixture's audit after `draft` ran once more with [definitionHash].
PipelineAudit _auditAfterNewDraft(String definitionHash) {
  final json = auditFixture('pipeline_audit');
  final draft = (json['nodes'] as List).cast<Map<String, dynamic>>().firstWhere(
    (node) => node['node_identity'] == _draft,
  );
  final attempts = draft['attempts'] as List;
  attempts.add({
    ...attempts.last as Map<String, dynamic>,
    'node_run_id': 'newest',
    'definition_hash': definitionHash,
  });
  return PipelineAudit.fromJson(json);
}

void main() {
  group('PipelineAudit', () {
    test('parses trends by time and by pack revision with their shifts', () {
      final audit = fixtureAudit();
      final draft = audit.nodes.firstWhere((n) => n.nodeIdentity == _draft);

      expect(audit.runs, hasLength(10));
      expect(audit.runs.first.runNumber, 10);
      expect(audit.hasTooFewRuns, isFalse);
      expect(draft.byTime, hasLength(10));
      expect(draft.byPackRevision.map((b) => b.packRevision), [
        'rev-a',
        'rev-b',
      ]);
      expect(draft.shifts.map((shift) => shift.metric), [
        'cost',
        'tokens',
        'duration_seconds',
      ]);
      expect(draft.shifts.first.relativeChange, 2.0);
      expect(draft.currentDefinitionHash, 'hash-draft-2');
    });

    test('a figure nobody reported stays null', () {
      final check = fixtureAudit().nodes.firstWhere(
        (n) => n.nodeIdentity == _check,
      );

      expect(check.byTime.first.cost, isNull);
      expect(check.byPackRevision.first.tokens, isNull);
      expect(check.byPackRevision.first.failureRate, 0.2);
    });

    test('findings name their runs and executions, suspects are ranked', () {
      final audit = fixtureAudit();
      final inconsistent = audit.findings.firstWhere(
        (finding) => finding.nodeIdentity == _check,
      );

      expect(inconsistent.category, AuditFindingCategory.inconsistency);
      expect(inconsistent.nodeRunIds, hasLength(10));
      expect(inconsistent.runIds, contains('run-4'));
      expect(audit.suspectIdentities, [_check, _archive]);
      expect(audit.suspects.last.category, AuditFindingCategory.fit);
    });

    test('tells too few runs and a node that ran too seldom', () {
      final audit = fixtureAudit();

      expect(fixtureAudit('pipeline_audit_too_few').hasTooFewRuns, isTrue);
      expect(
        audit.nodes.where((node) => node.tooFewRuns).map((n) => n.nodeIdentity),
        [_archive, _report],
      );
      expect(fixtureAudit('pipeline_audit_empty').runs, isEmpty);
    });
  });

  group('DeepAudit', () {
    test('parses the evidence, sessions, tier, estimate and cap of a plan', () {
      final plan = fixturePlan();
      final check = plan.nodes.firstWhere((n) => n.nodeIdentity == _check);

      expect(plan.canBeApproved, isTrue);
      expect(plan.approvedCapTokens, isNull);
      expect(
        plan.estimateTokens,
        plan.nodes.fold<int>(0, (sum, node) => sum + node.estimateTokens),
      );
      expect(check.sessions, 1);
      expect(check.modelTier, 'sonnet');
      expect(check.estimateBasis, 'evidence_size');
      expect(check.sources.single.kind, 'inline_script');
      expect(check.executions.map((e) => e.reason), ['diverging', 'diverging']);
      expect(plan.notCovered.single.nodeIdentity, _archive);
      expect(plan.requestedNodes, contains(_archive));
    });

    test('names the measured basis once a session was measured', () {
      final plan = fixturePlan('deep_audit_plan_suspects');

      expect(plan.nodes.single.estimateBasis, 'deep_audit_costs');
      expect(deepAuditBasisLabel('deep_audit_costs'), contains('measured'));
    });

    test('an already judged node leaves nothing to approve', () {
      final plan = fixturePlan('deep_audit_plan_already_judged');

      expect(plan.alreadyJudged, [_check]);
      expect(plan.canBeApproved, isFalse);
    });

    test('parses spend, coverage and verdicts of a finished audit', () {
      final audit = fixtureDeepAudit();
      final fit = audit
          .verdictsOf(_draft)
          .firstWhere((v) => v.verdict.scope == AuditScope.fit);

      expect(audit.hasEnded, isTrue);
      expect(audit.measuredTokens, 2000);
      expect(audit.measuredByNode, {_draft: 2000});
      expect(audit.approvedCapTokens, lessThan(audit.estimateTokens));
      expect(audit.allNotCovered.map((entry) => entry.nodeIdentity), [
        _archive,
        _report,
        _check,
      ]);
      expect(audit.allNotCovered.last.reason, startsWith('spend cap reached'));
      expect(fit.verdict.origin, 'projection_or_topology');
      expect(fit.verdict.handbookRule, 'node-type-selection');
      expect(fit.verdict.proposal, isNotNull);
      expect(fit.executionNodeRunIds, hasLength(2));
    });

    test("parses the platform's own captured replies", () {
      final got = DeepAudit.fromJson(
        auditFixture('deep_audit_get', isPlatform: true)['deep_audit']
            as Map<String, dynamic>,
      );
      final running = DeepAuditApproval.fromJson(
        auditFixture('deep_audit_approval_running', isPlatform: true),
      );
      final superseded = DeepAuditApproval.fromJson(
        auditFixture('deep_audit_approval_superseded', isPlatform: true),
      );

      expect(got.verdicts, hasLength(5));
      expect(got.allNotCovered.single.reason, 'dropped at approval');
      expect(running.wasSuperseded, isFalse);
      expect(running.audit.isActive, isTrue);
      expect(running.audit.allNotCovered, hasLength(1));
      expect(superseded.wasSuperseded, isTrue);
      expect(superseded.audit.canBeApproved, isTrue);
    });

    test('an unknown status is never offered for approval', () {
      final audit = fixtureDeepAudit({'status': 'paused_by_policy'});

      expect(audit.status, DeepAuditStatus.unknown);
      expect(audit.canBeApproved, isFalse);
    });

    test('node history carries the deep verdicts resting on an execution', () {
      final detail = NodeExecutionDetail.fromJson(
        auditFixture('node_history_execution'),
      );

      expect(detail.deepVerdicts, hasLength(5));
      expect(detail.deepVerdicts.first.deepAuditId, fixtureDeepAudit().id);
      expect(detail.auditVerdicts, isEmpty);
    });
  });

  group('standingDeepVerdicts', () {
    test('a judged node stands with its verdicts, others with none', () {
      final standing = standingDeepVerdicts(fixtureAudit(), [
        fixtureDeepAudit(),
      ]);

      expect(standing.keys, [_draft]);
      expect(
        AuditVerdictMark.worstLevel(standing[_draft]!),
        AuditBadgeLevel.warn,
      );
    });

    test('nothing stands once the definition changed', () {
      final standing = standingDeepVerdicts(
        _auditAfterNewDraft('hash-draft-3'),
        [fixtureDeepAudit()],
      );

      expect(standing, isEmpty);
    });

    test('verdicts stand again when the definition is restored', () {
      final standing = standingDeepVerdicts(
        _auditAfterNewDraft('hash-draft-2'),
        [fixtureDeepAudit()],
      );

      expect(standing.keys, [_draft]);
    });

    test('the newest audit wins, an unauditable verdict does not', () {
      Map<String, dynamic> verdict(String scope, String outcome) => {
        'node_run_id': 'x',
        'scope': scope,
        'verdict': outcome,
        'severity': outcome == 'finding' ? 'fail' : null,
        'node_identity': _draft,
      };
      final newer = fixtureDeepAudit({
        'id': 'newer',
        'created_at': '2026-05-01T00:00:00Z',
        'verdicts': [
          verdict('intent', 'finding'),
          verdict('correctness', 'pass'),
          verdict('fit', 'unauditable'),
        ],
      });

      final marks = {
        for (final mark in standingDeepVerdicts(fixtureAudit(), [
          fixtureDeepAudit(),
          newer,
        ])[_draft]!)
          mark.scope: mark.level,
      };

      expect(marks[AuditScope.intent], AuditBadgeLevel.fail);
      expect(marks[AuditScope.correctness], AuditBadgeLevel.clean);
      expect(marks[AuditScope.fit], AuditBadgeLevel.warn);
    });
  });
}
