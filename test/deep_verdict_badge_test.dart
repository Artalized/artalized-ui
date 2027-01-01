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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration_test/helpers/fake_pipeline_monitor_api_service.dart';
import 'support/audit_fakes.dart';
import 'support/req_ui_096_fakes.dart';

// REQ-UI-138 AC-4: the graph's node badge shows the latest deep verdict for the
// node's current definition, and none once that definition has changed.

const _prefix = 'reference:pipelines/subject.yaml/';
const _pipelineId = 'pipeline-audit-1';

class _AuditedMonitorService extends FakePipelineMonitorApiService
    with
        MonitorPipelineAuditSource,
        MonitorDeepAuditSource,
        MonitorRunAuditSource {
  _AuditedMonitorService()
    : super(
        runs: const [
          PipelineRun(
            id: 'run-10',
            runNumber: 10,
            branch: 'main',
            status: 'completed',
            startedAt: '2026-04-04T08:00:00Z',
          ),
        ],
        dagNodes: const [
          DagNode(
            id: 'draft',
            label: 'Draft',
            kind: DagNodeKind.agent,
            state: DagNodeState.completed,
          ),
          DagNode(
            id: 'check',
            label: 'Check',
            kind: DagNodeKind.script,
            state: DagNodeState.completed,
          ),
        ],
      );

  final audits = FakeAuditSource();

  /// The group every node of the run is in; null for a run without groups.
  String? group;

  @override
  Future<DagSnapshot> getDag(String runId) async => DagSnapshot(
    runId: runId,
    nodes: [
      for (final node in dagNodes)
        DagNode(
          id: node.id,
          label: node.label,
          kind: node.kind,
          state: node.state,
          group: group,
        ),
    ],
    edges: const [DagEdge(source: 'draft', target: 'check')],
    groups: {?group: null},
  );

  @override
  Future<RunAuditSnapshot> getRunAudit(String runId) async =>
      const RunAuditSnapshot(
        identitiesByScope: {
          'run-10': {'draft': '${_prefix}draft', 'check': '${_prefix}check'},
        },
      );

  @override
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  }) => audits.getPipelineAudit(lastRuns: lastRuns);

  @override
  Future<DeepAudit> planDeepAudit({
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  }) => throw UnimplementedError();

  @override
  Future<DeepAuditApproval> approveDeepAudit(
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  }) => throw UnimplementedError();

  @override
  Future<DeepAudit> getDeepAudit(String deepAuditId) =>
      audits.getDeepAudit(deepAuditId);

  @override
  Future<DeepAuditList?> listDeepAudits() => audits.listDeepAudits();
}

Future<PipelineMonitorController> _open(_AuditedMonitorService service) async {
  final controller = PipelineMonitorController(
    service: service,
    projectId: 'proj-1',
    pipelineId: _pipelineId,
  );
  await controller.initialize();
  await controller.refreshDeepVerdicts();
  return controller;
}

AuditBadgeLevel? _badge(PipelineMonitorController controller, String nodeId) =>
    controller.dag!.nodes
        .firstWhere((node) => node.id == nodeId)
        .auditBadgeLevel;

const _warning = AuditVerdictMark(
  scope: AuditScope.fit,
  verdict: AuditVerdictKind.finding,
  severity: AuditSeverity.warn,
);

PipelineAudit _auditWithDraftHash(String definitionHash) {
  final json = auditFixture('pipeline_audit');
  for (final node in (json['nodes'] as List).cast<Map<String, dynamic>>()) {
    if (node['node_identity'] != '${_prefix}draft') continue;
    (node['attempts'] as List).last['definition_hash'] = definitionHash;
  }
  return PipelineAudit.fromJson(json);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final deepAudit = fixtureDeepAudit();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await const DeepAuditStore().remember(_pipelineId, deepAudit.id);
  });

  test('a judged node carries its worst verdict, others none', () async {
    final service = _AuditedMonitorService()
      ..audits.deepAudits[deepAudit.id] = deepAudit;
    final controller = await _open(service);
    addTearDown(controller.dispose);

    expect(_badge(controller, 'draft'), AuditBadgeLevel.warn);
    // Its session was skipped at the cap, so it has no verdict.
    expect(_badge(controller, 'check'), isNull);
  });

  test('the badge goes once the definition has changed', () async {
    final service = _AuditedMonitorService()
      ..audits.deepAudits[deepAudit.id] = deepAudit;
    final controller = await _open(service);
    addTearDown(controller.dispose);
    expect(_badge(controller, 'draft'), isNotNull);

    service.audits.audit = _auditWithDraftHash('hash-draft-3');
    await controller.refreshDeepVerdicts();

    expect(_badge(controller, 'draft'), isNull);
  });

  group('a server that lists the deep audits', () {
    // Nothing was planned or opened on this device.
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('badges a node whose audit was started elsewhere', () async {
      final service = _AuditedMonitorService()
        ..audits.deepAuditList = const DeepAuditList(
          standingVerdicts: {
            '${_prefix}draft': [_warning],
          },
        );
      final controller = await _open(service);
      addTearDown(controller.dispose);

      expect(_badge(controller, 'draft'), AuditBadgeLevel.warn);
      expect(_badge(controller, 'check'), isNull);
      expect(service.audits.getCalls, isEmpty);
      expect(service.audits.auditCalls, isEmpty);
    });

    test('takes the badge away once it lists no verdict', () async {
      final service = _AuditedMonitorService()
        ..audits.deepAuditList = const DeepAuditList(
          standingVerdicts: {
            '${_prefix}draft': [_warning],
          },
        );
      final controller = await _open(service);
      addTearDown(controller.dispose);
      expect(_badge(controller, 'draft'), isNotNull);

      service.audits.deepAuditList = const DeepAuditList();
      await controller.refreshDeepVerdicts();

      expect(_badge(controller, 'draft'), isNull);
    });

    test('is believed over the audits this device knows', () async {
      await const DeepAuditStore().remember(_pipelineId, deepAudit.id);
      final service = _AuditedMonitorService()
        ..audits.deepAudits[deepAudit.id] = deepAudit
        ..audits.deepAuditList = const DeepAuditList();
      final controller = await _open(service);
      addTearDown(controller.dispose);

      expect(_badge(controller, 'draft'), isNull);
    });

    test('keeps the badges when a later read fails', () async {
      final service = _AuditedMonitorService()
        ..audits.deepAuditList = const DeepAuditList(
          standingVerdicts: {
            '${_prefix}draft': [_warning],
          },
        );
      final controller = await _open(service);
      addTearDown(controller.dispose);

      service.audits.listError = PipelineMonitorApiException('Disconnected');
      await controller.refreshDeepVerdicts();

      expect(controller.loadState, MonitorLoadState.ready);
      expect(_badge(controller, 'draft'), AuditBadgeLevel.warn);
    });

    test('is asked again while a listed audit runs', () async {
      final service = FakeAuditSource();
      final loader = StandingDeepVerdictLoader(
        service: service,
        pipelineId: _pipelineId,
      );

      service.deepAuditList = const DeepAuditList(
        audits: [DeepAuditSummary(id: 'a', status: DeepAuditStatus.running)],
      );
      await loader.load();
      expect(loader.hasActiveAudit, isTrue);

      service.deepAuditList = const DeepAuditList(
        audits: [DeepAuditSummary(id: 'a', status: DeepAuditStatus.completed)],
      );
      await loader.load();
      expect(loader.hasActiveAudit, isFalse);
    });
  });

  test('an older server and no known deep audit read no audit', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final service = _AuditedMonitorService();
    final controller = await _open(service);
    addTearDown(controller.dispose);

    expect(service.audits.auditCalls, isEmpty);
    expect(service.audits.getCalls, isEmpty);
  });

  test('a server that cannot serve the audit leaves the graph alone', () async {
    final service = _AuditedMonitorService()
      ..audits.deepAudits[deepAudit.id] = deepAudit
      ..audits.auditError = unknownRequest('pipeline_audit.get');
    final controller = await _open(service);
    addTearDown(controller.dispose);

    expect(controller.loadState, MonitorLoadState.ready);
    expect(_badge(controller, 'draft'), isNull);
  });

  testWidgets('a judged node inside a group carries its badge', (
    tester,
  ) async {
    await setSurface(tester, const Size(1600, 1400));
    final service = _AuditedMonitorService()
      ..group = 'writing'
      ..audits.deepAudits[deepAudit.id] = deepAudit;
    final controller = await _open(service);
    addTearDown(controller.dispose);
    await tester.pumpWidget(cockpitHost(controller, service));
    await tester.pumpAndSettle();
    final badge = find.byKey(DagNodeWidget.auditBadgeKey('draft'));
    // Every node ended, so the group starts closed and draws no node.
    expect(badge, findsNothing);

    controller.toggleGroup('writing');
    await tester.pumpAndSettle();
    expect(
      tester.widget<AuditVerdictBadge>(badge).level,
      AuditBadgeLevel.warn,
    );

    // Reading the verdicts again leaves the group open.
    await controller.refreshDeepVerdicts();
    await tester.pumpAndSettle();
    expect(badge, findsOneWidget);
  });

  testWidgets('the node card says the badge is a deep audit', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: DagNodeWidget(
            node: const DagNode(
              id: 'draft',
              label: 'Draft',
              kind: DagNodeKind.agent,
              state: DagNodeState.completed,
              auditVerdicts: [
                AuditVerdictMark(
                  scope: AuditScope.fit,
                  verdict: AuditVerdictKind.finding,
                  severity: AuditSeverity.warn,
                ),
              ],
            ),
            onTap: () {},
          ),
        ),
      ),
    );

    final badge = tester.widget<AuditVerdictBadge>(
      find.byKey(DagNodeWidget.auditBadgeKey('draft')),
    );
    expect(badge.level, AuditBadgeLevel.warn);
    expect(badge.tooltip, 'Deep audit finding: warn');
  });
}
