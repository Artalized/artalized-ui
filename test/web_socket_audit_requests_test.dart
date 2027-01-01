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

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/audit_fakes.dart';
import 'support/loopback_monitor_server.dart';

// REQ-UI-138: the audit requests on the wire, against a loopback socket that
// answers with the server's captured replies.

void main() {
  late LoopbackMonitorServer server;
  late WebSocketPipelineMonitorApiService service;
  late Map<String, dynamic> Function(Map<String, dynamic> request) answer;

  setUp(() async {
    answer = (request) => {
      'type': 'error',
      'message': "Unknown message type: '${request['type']}'",
      'request_id': request['request_id'],
    };
    server = await LoopbackMonitorServer.start((request) => answer(request));
    service = await server.connect(projectId: 'proj-1', pipelineId: 'pipe-1');
  });

  tearDown(() async {
    service.dispose();
    await server.stop();
  });

  Map<String, dynamic> lastRequest() =>
      {...server.received.last}..remove('request_id');

  test('pipeline_audit.get names the pipeline and the chosen runs', () async {
    answer = (_) => auditFixture('pipeline_audit');

    final audit = await service.getPipelineAudit(lastRuns: 50);

    expect(audit.nodes, hasLength(4));
    expect(lastRequest(), {
      'type': 'pipeline_audit.get',
      'project_id': 'proj-1',
      'pipeline_id': 'pipe-1',
      'last_runs': 50,
    });
  });

  test('two overlapping audits each get their own reply', () async {
    answer = (request) => request['last_runs'] == 2
        ? auditFixture('pipeline_audit_too_few')
        : auditFixture('pipeline_audit');

    final audits = await Future.wait([
      service.getPipelineAudit(lastRuns: 2),
      service.getPipelineAudit(lastRuns: 20),
    ]);

    expect(audits.map((audit) => audit.runs.length), [2, 10]);
  });

  test('deep_audit.plan sends the nodes and no approval', () async {
    answer = (_) => auditFixture('deep_audit_plan', isPlatform: true);

    final plan = await service.planDeepAudit(
      nodes: ['pack:pipe/a'],
      rejudge: ['pack:pipe/a'],
      lastRuns: 20,
    );

    expect(plan.status, DeepAuditStatus.proposed);
    expect(lastRequest(), {
      'type': 'deep_audit.plan',
      'project_id': 'proj-1',
      'pipeline_id': 'pipe-1',
      'nodes': ['pack:pipe/a'],
      'rejudge': ['pack:pipe/a'],
      'last_runs': 20,
    });
    expect(
      server.received.where((frame) => frame['type'] == 'deep_audit.approve'),
      isEmpty,
    );
  });

  test('deep_audit.approve always states the cap', () async {
    answer = (_) =>
        auditFixture('deep_audit_approval_running', isPlatform: true);

    final approval = await service.approveDeepAudit(
      'id-1',
      drop: ['pack:pipe/b'],
      capTokens: 900,
    );

    expect(approval.audit.isActive, isTrue);
    expect(lastRequest(), {
      'type': 'deep_audit.approve',
      'project_id': 'proj-1',
      'deep_audit_id': 'id-1',
      'drop': ['pack:pipe/b'],
      'cap_tokens': 900,
    });
  });

  test("a refused approval carries the server's words and field", () async {
    answer = (request) => {
      ...auditFixture('deep_audit_approval_refused', isPlatform: true),
      'request_id': request['request_id'],
    };

    await expectLater(
      service.approveDeepAudit('id-1', drop: const [], capTokens: 10),
      throwsA(
        isA<PipelineMonitorApiException>()
            .having((e) => e.field, 'field', 'cap_tokens')
            .having((e) => e.isUnknownRequest, 'isUnknownRequest', isFalse),
      ),
    );
  });

  test('deep_audit.get returns the audit under its own key', () async {
    answer = (_) => auditFixture('deep_audit_get', isPlatform: true);

    final audit = await service.getDeepAudit('id-1');

    expect(audit.measuredTokens, 2000);
    expect(audit.verdicts, hasLength(5));
  });

  test('deep_audit.list reads the audits and the standing verdicts', () async {
    answer = (_) => auditFixture('deep_audit_list', isPlatform: true);

    final list = (await service.listDeepAudits())!;

    expect(lastRequest(), {
      'type': 'deep_audit.list',
      'project_id': 'proj-1',
      'pipeline_id': 'pipe-1',
    });
    expect(list.audits.map((audit) => audit.status), [
      DeepAuditStatus.proposed,
      DeepAuditStatus.completed,
    ]);
    expect(list.audits.first.measuredTokens, isNull);
    expect(list.audits.last.measuredTokens, 2000);
    expect(list.audits.last.nodeCount, 2);
    expect(list.standingVerdicts.keys, [
      'reference:pipelines/subject.yaml/alpha',
    ]);
    expect(
      list.standingVerdicts.values.single.map((mark) => mark.scope),
      AuditScope.values,
    );
  });

  test('a server without deep_audit.list lists nothing, not an error', () async {
    expect(await service.listDeepAudits(), isNull);
  });

  test('another refusal of deep_audit.list is an error', () async {
    answer = (request) => {
      'type': 'error',
      'code': 'unavailable',
      'message': 'deep audit is not available',
      'request_id': request['request_id'],
    };

    await expectLater(
      service.listDeepAudits(),
      throwsA(isA<PipelineMonitorApiException>()),
    );
  });

  test('audit_patches.plan sends the findings and no approval', () async {
    answer = (_) => auditPatchFixture('audit_patch_plan');

    final plan = await service.planAuditPatches('id-3', verdictIds: ['id-4']);

    expect(plan.status, AuditPatchPlanStatus.proposed);
    expect(lastRequest(), {
      'type': 'audit_patches.plan',
      'project_id': 'proj-1',
      'deep_audit_id': 'id-3',
      'verdict_ids': ['id-4'],
    });
    expect(server.received, hasLength(1));
  });

  test('audit_patches.approve always states the cap', () async {
    answer = (_) => auditPatchFixture('audit_patch_approval');

    final plan = await service.approveAuditPatches(
      'id-1',
      drop: ['id-7'],
      capTokens: 900,
    );

    expect(plan.isActive, isTrue);
    expect(lastRequest(), {
      'type': 'audit_patches.approve',
      'project_id': 'proj-1',
      'plan_id': 'id-1',
      'drop': ['id-7'],
      'cap_tokens': 900,
    });
  });

  test('a refused patch approval carries the field at fault', () async {
    answer = (request) => {
      ...auditPatchFixture('audit_patch_approval_refused'),
      'request_id': request['request_id'],
    };

    await expectLater(
      service.approveAuditPatches('id-1', drop: const [], capTokens: 10),
      throwsA(
        isA<PipelineMonitorApiException>().having(
          (e) => e.field,
          'field',
          'cap_tokens',
        ),
      ),
    );
  });

  test('audit_patches.get returns the plan with its patches', () async {
    answer = (_) => auditPatchFixture('audit_patch_plan_get');

    final plan = await service.getAuditPatchPlan('id-1');

    expect(plan.patches, hasLength(4));
    expect(lastRequest(), {
      'type': 'audit_patches.get',
      'project_id': 'proj-1',
      'plan_id': 'id-1',
    });
  });

  test('audit_patches.list names a deep audit or a run', () async {
    answer = (_) => auditPatchFixture('audit_patches_list');

    expect(await service.listAuditPatches(deepAuditId: 'id-3'), hasLength(4));
    expect(lastRequest(), {
      'type': 'audit_patches.list',
      'project_id': 'proj-1',
      'deep_audit_id': 'id-3',
    });
    await service.listAuditPatches(runId: 'id-6');
    expect(lastRequest(), {
      'type': 'audit_patches.list',
      'project_id': 'proj-1',
      'run_id': 'id-6',
    });
  });

  test('a server without audit patches lists null, not an error', () async {
    expect(await service.listAuditPatches(runId: 'id-6'), isNull);
  });

  test('a server without the verbs is told apart, and asked again', () async {
    await expectLater(
      service.getPipelineAudit(),
      throwsA(
        isA<PipelineMonitorApiException>().having(
          (e) => e.isUnknownRequest,
          'isUnknownRequest',
          isTrue,
        ),
      ),
    );

    // The refused request does not hold up the next one.
    answer = (_) => auditFixture('pipeline_audit');
    expect((await service.getPipelineAudit()).runs, isNotEmpty);
  });

  test('a lost connection fails an audit request that is out', () async {
    final asked = Completer<void>();
    answer = (_) {
      asked.complete();
      return const {'type': 'ignored'};
    };
    final request = service.getPipelineAudit();
    final failure = expectLater(
      request,
      throwsA(isA<PipelineMonitorApiException>()),
    );
    await asked.future;
    await server.dropConnections();
    await failure;
  });
}
