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

import 'package:artalized_ui/artalized_ui.dart';

/// One reply of a captured wire fixture. `deep_audit_wire.json` is the
/// platform's own capture; `pipeline_audit_wire.json` was captured from the same
/// server code over a seeded history (doc/test.md, "Wire fixtures").
Map<String, dynamic> auditFixture(String reply, {bool isPlatform = false}) =>
    _fixtureReply(isPlatform ? 'deep_audit_wire' : 'pipeline_audit_wire', reply);

/// One reply of the platform's own capture of the audit patch calls.
Map<String, dynamic> auditPatchFixture(String reply) =>
    _fixtureReply('audit_patch_wire', reply);

Map<String, dynamic> _fixtureReply(String name, String reply) {
  final file = File('integration_test/fixtures/$name.json');
  final replies = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return replies[reply] as Map<String, dynamic>;
}

PipelineAudit fixtureAudit([String reply = 'pipeline_audit']) =>
    PipelineAudit.fromJson(auditFixture(reply));

DeepAudit fixturePlan([String reply = 'deep_audit_plan']) =>
    DeepAudit.fromJson(auditFixture(reply)['plan'] as Map<String, dynamic>);

/// The finished deep audit of the fixture, with [changes] over its record.
DeepAudit fixtureDeepAudit([Map<String, dynamic> changes = const {}]) =>
    DeepAudit.fromJson({
      ...auditFixture('deep_audit_get')['deep_audit'] as Map<String, dynamic>,
      ...changes,
    });

typedef ApproveCall = ({String id, List<String> drop, int capTokens});
typedef PlanCall = ({List<String> nodes, List<String> rejudge, int? lastRuns});

/// Answers audit requests from what the test sets and records every call.
class FakeAuditSource
    with MonitorPipelineAuditSource, MonitorDeepAuditSource {
  PipelineAudit audit = fixtureAudit();
  Object? auditError;
  Object? planError;
  Object? approveError;
  DeepAudit plan = fixturePlan();
  DeepAuditApproval? approval;

  /// What `deep_audit.get` answers per id; an id not in it is refused.
  final Map<String, DeepAudit> deepAudits = {};

  final List<({int? lastRuns, String? startedAfter})> auditCalls = [];
  final List<PlanCall> planCalls = [];
  final List<ApproveCall> approveCalls = [];
  final List<String> getCalls = [];

  /// What `deep_audit.list` answers; null is a server without the call.
  DeepAuditList? deepAuditList;
  Object? listError;

  @override
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  }) async {
    auditCalls.add((lastRuns: lastRuns, startedAfter: startedAfter));
    if (auditError case final error?) throw error;
    return audit;
  }

  @override
  Future<DeepAudit> planDeepAudit({
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  }) async {
    planCalls.add((nodes: nodes, rejudge: rejudge, lastRuns: lastRuns));
    if (planError case final error?) throw error;
    return plan;
  }

  @override
  Future<DeepAuditApproval> approveDeepAudit(
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  }) async {
    approveCalls.add((id: deepAuditId, drop: drop, capTokens: capTokens));
    if (approveError case final error?) throw error;
    return approval!;
  }

  @override
  Future<DeepAudit> getDeepAudit(String deepAuditId) async {
    getCalls.add(deepAuditId);
    final deepAudit = deepAudits[deepAuditId];
    if (deepAudit == null) {
      throw PipelineMonitorApiException('no such deep-audit plan');
    }
    return deepAudit;
  }

  @override
  Future<DeepAuditList?> listDeepAudits() async {
    if (listError case final error?) throw error;
    return deepAuditList;
  }
}

AuditPatchPlan fixturePatchPlan([
  String reply = 'audit_patch_plan',
  Map<String, dynamic> changes = const {},
]) => AuditPatchPlan.fromJson({
  ...auditPatchFixture(reply)['plan'] as Map<String, dynamic>,
  ...changes,
});

List<AuditPatch> fixturePatches([String reply = 'audit_patches_list']) =>
    AuditPatch.parseList(auditPatchFixture(reply)['audit_patches']);

/// The finished deep audit whose findings the patch fixture is about: one per
/// planned finding, the fit finding it refuses and one verdict that passed.
DeepAudit fixturePatchableAudit() {
  final plan =
      auditPatchFixture('audit_patch_plan')['plan'] as Map<String, dynamic>;
  final entries = plan['plan'] as Map<String, dynamic>;
  Map<String, dynamic> verdict(Map<String, dynamic> finding) => {
    'verdict_id': finding['verdict_id'],
    'node_run_id': 'id-5',
    'node_identity': finding['node_identity'],
    'scope': finding['scope'],
    'verdict': 'finding',
    'reason': finding['finding'] ?? 'use a script node',
  };
  return DeepAudit.fromJson({
    'id': plan['deep_audit_id'],
    'status': 'completed',
    'verdicts': [
      for (final finding in [
        ...entries['findings'] as List,
        ...entries['not_patched'] as List,
      ])
        verdict(finding as Map<String, dynamic>),
      {
        'verdict_id': 'passed',
        'node_run_id': 'id-5',
        'node_identity': 'workspace:ap/check',
        'scope': 'robustness',
        'verdict': 'pass',
        'reason': 'fine',
      },
    ],
  });
}

typedef PatchApproveCall = ({String id, List<String> drop, int capTokens});

/// A server that also patches findings; [FakeAuditSource] is one that does not.
class FakeAuditPatchSource extends FakeAuditSource
    with MonitorAuditPatchSource {
  /// What `audit_patches.list` answers; null is a server without the call.
  List<AuditPatch>? patches = const [];
  Object? patchListError;
  Object? patchPlanError;
  Object? patchApproveError;
  AuditPatchPlan patchPlan = fixturePatchPlan();
  AuditPatchPlan approvedPlan = fixturePatchPlan('audit_patch_approval');

  /// What `audit_patches.get` answers.
  AuditPatchPlan storedPlan = fixturePatchPlan('audit_patch_plan_get');

  final List<List<String>> patchPlanCalls = [];
  final List<PatchApproveCall> patchApproveCalls = [];
  int patchPlanReads = 0;

  @override
  Future<AuditPatchPlan> planAuditPatches(
    String deepAuditId, {
    required List<String> verdictIds,
  }) async {
    patchPlanCalls.add(verdictIds);
    if (patchPlanError case final error?) throw error;
    return patchPlan;
  }

  @override
  Future<AuditPatchPlan> approveAuditPatches(
    String planId, {
    required List<String> drop,
    required int capTokens,
  }) async {
    patchApproveCalls.add((id: planId, drop: drop, capTokens: capTokens));
    if (patchApproveError case final error?) throw error;
    return approvedPlan;
  }

  @override
  Future<AuditPatchPlan> getAuditPatchPlan(String planId) async {
    patchPlanReads++;
    return storedPlan;
  }

  @override
  Future<List<AuditPatch>?> listAuditPatches({
    String? deepAuditId,
    String? runId,
  }) async {
    if (patchListError case final error?) throw error;
    return patches;
  }
}

/// The platform's own capture of `deep_audit.list`.
DeepAuditList fixtureDeepAuditList() =>
    DeepAuditList.fromJson(auditFixture('deep_audit_list', isPlatform: true));

/// What a server without a request type answers.
PipelineMonitorApiException unknownRequest(String type) =>
    PipelineMonitorApiException("Unknown message type: '$type'");
