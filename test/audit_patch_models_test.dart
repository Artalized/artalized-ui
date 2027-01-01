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

// REQ-PIPELINE-109: the audit patch models, on the platform's own capture
// (integration_test/fixtures/audit_patch_wire.json).

AuditPatch _patchOf(List<AuditPatch> patches, String verdictId) =>
    patches.firstWhere((patch) => patch.verdictId == verdictId);

void main() {
  test('a proposal has files, the estimate by step and what is refused', () {
    final plan = fixturePatchPlan();

    expect(plan.status, AuditPatchPlanStatus.proposed);
    expect(plan.approvedCapTokens, isNull);
    expect(plan.chargedTokens, isNull);
    expect(plan.findings.map((finding) => finding.scopeLabel), [
      'Correctness',
      'Intent',
      'Efficiency',
    ]);
    final report = plan.findings.last;
    expect(report.patchableFiles, ['report.md']);
    expect(report.samplesPerSide, 3);
    expect(report.canBeProven, isTrue);
    expect(report.executions.single.replayProblem, isNull);
    expect(report.steps.map((step) => (step.label, step.tokens, step.basis)), [
      ('Write the patch', 1000, 'evidence_size'),
      ('Replay', 600, 'definition_mean'),
      ('Judge the result', 1000, 'evidence_size'),
    ]);
    expect(plan.notPatched.single.scopeLabel, 'Fit');
    expect(plan.notPatched.single.reason, startsWith('a fit finding asks'));
  });

  test('a finished plan has its patches, what changed and the cost', () {
    final plan = fixturePatchPlan('audit_patch_plan_get');
    final proven = _patchOf(plan.patches, 'id-4');

    expect(plan.status, AuditPatchPlanStatus.completed);
    expect(proven.changedFiles, ['check.sh']);
    expect(proven.changeSummary, 'fixed');
    expect(proven.costs.map((cost) => cost.measuredTokens), [null, null, 7]);
    expect(proven.costs.map((cost) => cost.chargedTokens), [1000, 0, 7]);
    expect(plan.chargedTokens, 1007 + 1007 + 1660);
  });

  test('the listing tells proven, unproven and not patched apart', () {
    final patches = fixturePatches();

    expect(patches.map((patch) => patch.status), [
      AuditPatchStatus.notPatched,
      AuditPatchStatus.proven,
      AuditPatchStatus.proven,
      AuditPatchStatus.unproven,
    ]);
    final proven = _patchOf(patches, 'id-4');
    expect(proven.blocksAnother, isTrue);
    expect(proven.evidence.single.patched.verdict, AuditVerdictKind.pass);
    expect(proven.evidence.single.original.verdict, isNull);
    expect(proven.evidence.single.original.medianTokens, isNull);
    expect(proven.test!.passedOnInstalled, isFalse);
    expect(proven.test!.passedOnPatched, isTrue);
    final unproven = _patchOf(patches, 'id-8');
    expect(unproven.blocksAnother, isFalse);
    expect(unproven.reason, contains('rose from 100 to 120'));
    expect(unproven.evidence.single.original.medianTokens, 100);
    expect(unproven.evidence.single.patched.medianTokens, 120);
    expect(unproven.test, isNull);
  });

  test('a merged patch has its run, commit and metrics', () {
    final merged = _patchOf(fixturePatches('audit_patches_list_merged'), 'id-4');

    expect(merged.integration!.isMerged, isTrue);
    expect(merged.integration!.runId, 'id-24');
    expect(merged.integration!.commit, startsWith('c0ffee'));
    final metrics = merged.metrics!;
    expect(metrics.afterHash, 'hash-3');
    expect(metrics.before!.duration.p50, 4);
    expect(metrics.after!.duration.p50, 2);
    expect(metrics.delta!['duration_seconds.p50']!.relative, -0.5);
  });

  test('an unknown status is neither active nor offered for approval', () {
    final plan = fixturePatchPlan('audit_patch_plan', {'status': 'paused'});

    expect(plan.status, AuditPatchPlanStatus.unknown);
    expect(plan.isActive, isFalse);
    expect(
      AuditPatch.fromJson(const {'status': 'waiting'}).status,
      AuditPatchStatus.unknown,
    );
  });

  test('a deep verdict carries the id a plan names it by', () {
    final verdicts = DeepAudit.fromJson(
      auditFixture('deep_audit_get', isPlatform: true)['deep_audit']
          as Map<String, dynamic>,
    ).verdicts;

    expect(verdicts.map((verdict) => verdict.id), everyElement(isNotNull));
    // The client's own older capture has none.
    expect(fixtureDeepAudit().verdicts.first.id, isNull);
  });
}
