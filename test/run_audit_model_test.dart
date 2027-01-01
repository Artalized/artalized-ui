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

// REQ-PIPELINE-107: parsing of the run audit from the server's own replies
// (the fixture is captured from the real handlers, see
// server/tests/test_api.py::test_run_audit_ui_fixture_matches_real_wire) and
// the worst-verdict rule behind a node's badge.

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            'integration_test/fixtures/run_audit_wire.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

void main() {
  group('RunAuditSnapshot.fromRunPayload', () {
    test('parses the audit block of a completed audit', () {
      final run =
          _fixture()['runs_get_completed']['run'] as Map<String, dynamic>;

      final audit = RunAuditSnapshot.fromRunPayload(run).audit!;

      expect(audit.status, RunAuditStatus.completed);
      expect(audit.done, 5);
      expect(audit.total, 5);
      expect(audit.scopes, AuditScope.values);
      expect(audit.agentSample, 3);
      // Three judged findings plus one reused from the cache.
      expect(audit.findingCount, 4);
      expect(audit.cachedFindingCount, 1);
      final cached = audit.verdicts.singleWhere(
        (v) => v.verdict == AuditVerdictKind.cached,
      );
      expect(cached.cachedVerdict, AuditVerdictKind.finding);
      expect(cached.isFinding, isTrue);
      expect(cached.verdictLabel, 'Finding (cached)');
      expect(audit.tokenCost.total, 150);
      expect(audit.tokenCost.cacheRead, isNull);
      expect(
        audit.verdicts.where((v) => v.verdict == AuditVerdictKind.unauditable),
        hasLength(1),
      );
    });

    test('indexes node identities by sub-run scope and node id', () {
      final snapshot = RunAuditSnapshot.fromRunPayload(const {
        'id': 'run-1',
        'node_runs': [
          {
            'node_id': 'uuid-plan',
            'short_id': 'plan',
            'variable_scope': 'run-1',
            'node_identity': 'pack:pipe/plan',
          },
          {
            'node_id': 'check',
            'variable_scope': 'run-1/invoke',
            'node_identity': 'pack:pipe/invoke#attempt2/check',
          },
        ],
      });

      expect(snapshot.identityFor('run-1', 'plan'), 'pack:pipe/plan');
      expect(snapshot.identityFor('run-1', 'uuid-plan'), 'pack:pipe/plan');
      // A retried sub-run is audited under one identity.
      expect(
        snapshot.identityFor('run-1/invoke', 'check'),
        'pack:pipe/invoke/check',
      );
      // A node that has not run yet takes its scope's prefix.
      expect(snapshot.identityFor('run-1', 'deploy'), 'pack:pipe/deploy');
      expect(snapshot.identityFor('run-1/other', 'check'), isNull);
    });

    test('a run launched without an audit has no audit block', () {
      final run = Map<String, dynamic>.from(
        _fixture()['runs_get_completed']['run'] as Map<String, dynamic>,
      )..['audit'] = null;

      expect(RunAuditSnapshot.fromRunPayload(run).audit, isNull);
    });
  });

  group('AuditVerdictMark.worstLevel', () {
    AuditVerdictMark mark(AuditVerdictKind kind, [AuditSeverity? severity]) =>
        AuditVerdictMark(
          scope: AuditScope.intent,
          verdict: kind,
          severity: severity,
        );

    test('orders fail > warn > info > unauditable > clean', () {
      final ordered = [
        mark(AuditVerdictKind.finding, AuditSeverity.fail),
        mark(AuditVerdictKind.finding, AuditSeverity.warn),
        mark(AuditVerdictKind.finding, AuditSeverity.info),
        mark(AuditVerdictKind.unauditable),
        mark(AuditVerdictKind.pass),
      ];
      for (var index = 0; index < ordered.length - 1; index++) {
        expect(
          AuditVerdictMark.worstLevel(ordered.sublist(index)),
          ordered[index].level,
        );
      }
    });

    test(
      'a cached verdict is as clean as a pass, even beside nothing else',
      () {
        expect(
          AuditVerdictMark.worstLevel([mark(AuditVerdictKind.cached)]),
          AuditBadgeLevel.clean,
        );
      },
    );

    test('a cached verdict that reused a finding badges as that finding', () {
      const reused = AuditVerdictMark(
        scope: AuditScope.robustness,
        verdict: AuditVerdictKind.cached,
        severity: AuditSeverity.warn,
        cachedVerdict: AuditVerdictKind.finding,
      );
      expect(AuditVerdictMark.worstLevel([reused]), AuditBadgeLevel.warn);
    });

    test('no marks means no badge', () {
      expect(AuditVerdictMark.worstLevel(const []), isNull);
    });
  });

  test('the node history carries the audit cost once, on the execution', () {
    final detail = NodeExecutionDetail.fromJson(
      _fixture()['node_history_get_check'] as Map<String, dynamic>,
    );

    expect(detail.auditVerdicts, hasLength(2));
    expect(detail.auditTokens?.total, 62);
    expect(detail.auditTokens?.input, 50);
  });

  test('RunAuditChange parses the pushed audit status and progress', () {
    final change = RunAuditChange.tryParse(
      _fixture()['run_audit_changed'] as Map<String, dynamic>,
    )!;

    expect(change.runId, 'run-audit-1');
    expect(change.status, RunAuditStatus.running);
    expect(change.done, 2);
    expect(change.total, 5);
  });
}
