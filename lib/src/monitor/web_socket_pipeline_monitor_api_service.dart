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
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../models/chat_message.dart';
import '../models/chat_thread.dart';
import '../models/dag_snapshot.dart';
import '../models/audit_patch.dart';
import '../models/deep_audit.dart';
import '../models/hitl.dart';
import '../models/hitl_draft.dart';
import '../models/incident.dart';
import '../models/node_analytics.dart';
import '../models/node_history.dart';
import '../models/node_replay.dart';
import '../models/node_interaction_turn.dart';
import '../models/node_output.dart';
import '../models/node_run_detail.dart';
import '../models/node_run_scope.dart';
import '../models/node_usage.dart';
import '../models/pipeline_audit.dart';
import '../models/pipeline_run.dart';
import '../models/run_audit.dart';
import '../models/run_usage_ledger.dart';
import 'pipeline_monitor_api_service.dart';

// Maintains a single long-lived authenticated WebSocket connection for the
// pipeline monitor. The connection is opened on first use via [initialize] and
// kept alive for the lifetime of the service (until [dispose] is called).
// Request/response calls (listRuns, getDag, getNodeOutputs) send a typed JSON
// message and wait for the matching response; push notifications (state changes,
// output chunks, HITL items) are forwarded to broadcast streams.
//
// Server response type mapping (server → Flutter case):
//   runs_list               → listRuns completer
//   run_dag                 → getDag completer (payload under 'dag' key)
//   run                     → getNodeOutputs completer (node_runs, no output data yet)
//   node_run_state_changed  → stateChanges stream
//   hitl.pending            → hitlPending stream
//   hitl.get_chunk          → hitlPromptChunks stream
//   node_run.draft          → draftUpdates stream (initial read, REQ-SERVER-022)
//   draft_updated           → draftUpdates stream (live push, REQ-SERVER-022)
//   hitl.respond.message_ok → respondToHitlMessage completer
//   hitl.respond.accept_ok  → respondToHitlAccept completer
//   pipeline_triggered      → triggerRun completer
//   run_state_changed       → runStateChanges stream
//   runs_subscribed         → subscription completer
//   run_usage               → getRunUsageLedger completer (REQ-PIPELINE-090)
//   run_interactions        → getNodeInteractions completer (REQ-PIPELINE-090)
//   node_history            → listNodeHistory completer (REQ-SERVER-039)
//   node_history_execution  → getNodeExecution completer (REQ-SERVER-039)
//   node_history_storage    → getNodeHistoryStorage completer (REQ-SERVER-039)
//   node_history_analytics  → getNodeAnalytics completer (REQ-UI-112)
//   node_history_comparison → compareNodeDefinitions completer (REQ-UI-112)
//   pipeline_audit          → getPipelineAudit (REQ-UI-138)
//   deep_audit_plan         → planDeepAudit (REQ-UI-138)
//   deep_audit_approval     → approveDeepAudit (REQ-UI-138)
//   deep_audit              → getDeepAudit (REQ-UI-138)
//   deep_audit_list         → listDeepAudits (REQ-UI-138)
//   audit_patch_plan        → planAuditPatches / getAuditPatchPlan
//   audit_patch_approval    → approveAuditPatches (REQ-PIPELINE-109)
//   audit_patches_list      → listAuditPatches (REQ-PIPELINE-109)
//   node_history_replay     → launchNodeReplay completer (REQ-PIPELINE-108)
//   node_history_replay_comparison  → getReplayComparison completer
//   node_history_replay_comparisons → listReplayComparisons completer
//   incidents_list          → listIncidents completer (REQ-SERVER-028)
//   incident_resolved       → resolveIncident completer (REQ-SERVER-028)
//   incident_created        → incidentCreated stream (REQ-SERVER-028)
//   runs.cancel_ok          → cancelRun completer (REQ-UI-083)
//   runs.pause_ok           → pauseRun completer (REQ-SERVER-037)
//   runs.resume_ok          → resumeRun completer (REQ-SERVER-037)
class WebSocketPipelineMonitorApiService
    with
        MonitorNodeRunDetailSource,
        MonitorIncidentSource,
        MonitorRunLookupSource,
        MonitorRunUsageSource,
        MonitorTokenEconomicsSource,
        MonitorRunControlSource,
        MonitorRunAuditSource,
        MonitorIntegrationSource,
        MonitorScopedDagSource,
        MonitorScopedThreadSource,
        HitlChoiceAnswering,
        RunAnswerPermission,
        MonitorNodeHistorySource,
        MonitorNodeAnalyticsSource,
        MonitorPipelineAuditSource,
        MonitorDeepAuditSource,
        MonitorAuditPatchSource,
        MonitorNodeReplaySource
    implements PipelineMonitorApiService {
  WebSocketPipelineMonitorApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  bool _isConnected = false;

  String? _projectId;
  String? _pipelineId;

  // Completers for in-flight one-shot requests.
  Completer<List<PipelineRun>>? _listRunsCompleter;
  // bug-001: `runs.dag` replies are matched to their request by the
  // `(run_id, variable_scope)` the server echoes, not by one shared slot, so a
  // top-level refresh and a drill-in request in flight together both settle.
  final Map<String, Completer<DagSnapshot>> _getDagCompleters = {};
  Completer<Map<String, NodeOutput>>? _getNodeOutputsCompleter;
  Completer<RunUsageLedger>? _getRunUsageLedgerCompleter;
  Completer<NodeInteractions>? _getNodeInteractionsCompleter;
  Completer<NodeHistoryPage>? _listNodeHistoryCompleter;
  Completer<NodeExecutionDetail>? _getNodeExecutionCompleter;
  Completer<NodeHistoryStorage>? _getNodeHistoryStorageCompleter;
  Completer<NodeAnalytics>? _getNodeAnalyticsCompleter;
  Completer<NodeComparison>? _compareNodeDefinitionsCompleter;
  // REQ-UI-138: the outstanding audit requests by reply type. A reply names no
  // request, so requests of one type wait for each other ([_auditTurns]) and a
  // reply always belongs to the one that is out.
  final Map<String, Completer<Map<String, dynamic>>> _auditReplies = {};
  final Map<String, Future<void>> _auditTurns = {};
  Completer<NodeReplayLaunch>? _launchNodeReplayCompleter;
  Completer<NodeReplayComparison>? _getReplayComparisonCompleter;
  Completer<NodeReplayComparisonList>? _listReplayComparisonsCompleter;
  // REQ-UI-036: the same `runs.get` `run` frame that yields node outputs also
  // carries each node run's timeline + resolved inputs. They are parsed and
  // cached here on every `run` frame so `getNodeRunDetails` returns them
  // without a second `runs.get` round-trip (a second request would desync the
  // strictly-sequential request/response protocol the monitor fixtures rely
  // on, and getNodeOutputs is always awaited immediately before it).
  Map<String, NodeRunDetail> _lastNodeRunDetails = const {};
  // REQ-BUG-031: the same frame's raw `run` payload, so the node runs of a
  // called pipeline can be indexed by scope on demand.
  Map<String, dynamic>? _lastRunPayload;
  // REQ-PIPELINE-076: the same `run` frame's `usage_total` sibling, cached
  // the same way and for the same reason as [_lastNodeRunDetails].
  NodeUsage? _lastRunUsageTotal;
  // REQ-PIPELINE-107: the same frame's run audit block and per-node verdict
  // marks, cached the same way and for the same reason.
  RunAuditSnapshot _lastRunAudit = RunAuditSnapshot.empty;
  Completer<void>? _triggerRunCompleter;
  Completer<void>? _respondToHitlMessageCompleter;
  Completer<void>? _respondToHitlAcceptCompleter;
  Completer<void>? _respondToHitlReviewDecideCompleter;
  Completer<bool>? _fetchDraftCompleter;
  String? _pendingFetchDraftNodeRunId;
  // REQ-UI-050 AC-016: in-flight hitl.history replay request, keyed by the DAG
  // node id echoed back in the `hitl.history` response so a stale response for
  // a previously-open thread cannot resolve the current request.
  Completer<NodeThreadHistory>? _fetchThreadHistoryCompleter;
  String? _pendingThreadHistoryNodeId;
  String? _pendingThreadHistoryScope;
  // bug-005: the run id paired with `_pendingThreadHistoryNodeId`, so a second
  // `fetchThreadHistory` call for the exact same (run, node) in-flight request
  // can be recognised and coalesced onto the first instead of orphaning it.
  String? _pendingThreadHistoryRunId;
  Completer<void>? _subscribeProjectCompleter;
  // REQ-SERVER-028: in-flight incidents.list / incidents.resolve requests.
  Completer<List<Incident>>? _listIncidentsCompleter;
  Completer<Incident>? _resolveIncidentCompleter;
  // REQ-UI-083: in-flight runs.cancel request.
  Completer<void>? _cancelRunCompleter;
  // REQ-SERVER-037: in-flight runs.pause / runs.resume requests.
  Completer<void>? _pauseRunCompleter;
  Completer<void>? _resumeRunCompleter;

  // Per-(scope, scope_id) FIFO of pending subscribe / unsubscribe completers.
  // The server's runs_subscribed / runs_unsubscribed response echoes scope +
  // scope_id, so we match the next pending completer for that pair. Lists
  // (not single completers) so rapid sub/unsub cycles on the same run id
  // resolve in send order without dropping responses.
  final Map<(String, String), List<Completer<void>>>
      _pendingSubscriptionCompleters = {};
  final Map<(String, String), List<Completer<void>>>
      _pendingUnsubscriptionCompleters = {};

  // ── Chat (REQ-UI-039 / REQ-SERVER-020) ──────────────────────────────────

  // Context for in-flight chat.get_thread request.
  Completer<List<ChatMessage>>? _getChatThreadCompleter;
  String? _pendingChatThreadRunId;

  // Context for in-flight chat.post_message request.
  Completer<({int id, String createdAt})>? _postChatMessageCompleter;

  // Context for in-flight chat.mark_read request.
  Completer<void>? _markChatReadCompleter;

  // Context for in-flight chat.list_threads request.
  Completer<List<ChatThread>>? _listChatThreadsCompleter;

  final _chatMessagePostedController =
      StreamController<ChatMessagePosted>.broadcast();

  final _stateChangesController =
      StreamController<DagNodeStateChange>.broadcast();
  final _outputChunksController = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPendingController = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunksController =
      StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdatesController = StreamController<HitlDraft>.broadcast();
  final _runStateController = StreamController<RunStatusChange>.broadcast();
  final _runAuditController = StreamController<RunAuditChange>.broadcast();
  final _integrationChangedController = StreamController<String>.broadcast();
  // REQ-SERVER-028: server-push feed of newly created incident rows
  // (`incident_created` broadcast), mirroring the push controllers above.
  final _incidentCreatedController = StreamController<Incident>.broadcast();

  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChangesController.stream;

  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunksController.stream;

  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPendingController.stream;

  @override
  Stream<HitlPromptChunk> get hitlPromptChunks =>
      _hitlPromptChunksController.stream;

  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdatesController.stream;

  @override
  Stream<RunStatusChange> get runStateChanges => _runStateController.stream;

  @override
  Stream<ChatMessagePosted> get chatMessagePosted =>
      _chatMessagePostedController.stream;

  @override
  Stream<Incident> get incidentCreated => _incidentCreatedController.stream;

  @override
  Future<void> initialize(String projectId, String pipelineId) async {
    _projectId = projectId;
    _pipelineId = pipelineId;
    await _connect();
    await _subscribeProject(projectId);
  }

  @override
  Future<List<PipelineRun>> listRuns() async {
    _assertConnected();
    return _sendRequest<List<PipelineRun>>(
      {
        'type': 'runs.list',
        'project_id': _projectId,
        'pipeline_id': _pipelineId,
      },
      slot: () => _listRunsCompleter,
      setSlot: (c) => _listRunsCompleter = c,
    );
  }

  @override
  Future<DagSnapshot> getDag(String runId) => _requestDag(runId, null);

  // REQ-UI-113: `runs.dag` with the optional `variable_scope` key returns the
  // callee DAG of that sub-run; omitting it keeps the top-level reply.
  @override
  Future<DagSnapshot> getScopedDag(String runId, String variableScope) =>
      _requestDag(runId, variableScope);

  static String _dagKey(String runId, String? variableScope) =>
      '$runId|${variableScope ?? runId}';

  Future<DagSnapshot> _requestDag(String runId, String? variableScope) async {
    _assertConnected();
    final key = _dagKey(runId, variableScope);
    final inFlight = _getDagCompleters[key];
    if (inFlight != null && !inFlight.isCompleted) return inFlight.future;
    return _sendRequest<DagSnapshot>(
      {
        'type': 'runs.dag',
        'run_id': runId,
        'project_id': _projectId,
        'variable_scope': ?variableScope,
      },
      slot: () => _getDagCompleters[key],
      setSlot: (c) {
        if (c == null) {
          _getDagCompleters.remove(key);
        } else {
          _getDagCompleters[key] = c;
        }
      },
    );
  }

  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) async {
    _assertConnected();
    return _sendRequest<Map<String, NodeOutput>>(
      {
        'type': 'runs.get',
        'run_id': runId,
        'project_id': _projectId,
      },
      slot: () => _getNodeOutputsCompleter,
      setSlot: (c) => _getNodeOutputsCompleter = c,
    );
  }

  @override
  Future<PipelineRun?> findRun(String runId) async {
    try {
      // `runs.get`, which refuses a run of another project.
      await getNodeOutputs(runId);
    } on PipelineMonitorApiException catch (error) {
      if (error.code == 'not_found') return null;
      rethrow;
    }
    final payload = _lastRunPayload;
    return payload == null ? null : PipelineRun.fromJson(payload);
  }

  @override
  Future<Map<String, NodeRunDetail>> getNodeRunDetails(String runId) async {
    // Returns the details cached from the most recent `runs.get` `run` frame.
    // The monitor controller always awaits getNodeOutputs (which drives that
    // frame) immediately before calling this, so the cache is fresh for runId.
    return _lastNodeRunDetails;
  }

  @override
  Future<Map<String, String>> getScopedNodeRunIds(
    String runId,
    String scope,
  ) async {
    // Same freshness contract as [getNodeRunDetails].
    final payload = _lastRunPayload;
    if (payload == null || payload['id'] != runId) {
      return const {};
    }
    return parseNodeRunIdsForScope(payload, scope);
  }

  @override
  Future<RunAuditSnapshot> getRunAudit(String runId) async {
    // Same freshness contract as [getNodeRunDetails].
    return _lastRunAudit;
  }

  @override
  Stream<RunAuditChange> get runAuditChanges => _runAuditController.stream;

  @override
  Stream<String> get integrationChangedRunIds =>
      _integrationChangedController.stream;

  @override
  Future<NodeUsage?> getRunUsageTotal(String runId) async {
    // Same freshness contract as [getNodeRunDetails]: returns the total
    // cached from the most recent `runs.get` `run` frame.
    return _lastRunUsageTotal;
  }

  @override
  Future<RunUsageLedger> getRunUsageLedger(String runId) async {
    _assertConnected();
    return _sendRequest<RunUsageLedger>(
      {
        'type': 'runs.usage',
        'run_id': runId,
        'project_id': _projectId,
      },
      slot: () => _getRunUsageLedgerCompleter,
      setSlot: (c) => _getRunUsageLedgerCompleter = c,
    );
  }

  @override
  Future<NodeInteractions> getNodeInteractions(String runId, String nodeId,
      {int? attempt}) async {
    _assertConnected();
    return _sendRequest<NodeInteractions>(
      {
        'type': 'runs.interactions',
        'run_id': runId,
        'project_id': _projectId,
        'node_id': nodeId,
        'attempt': ?attempt,
      },
      slot: () => _getNodeInteractionsCompleter,
      setSlot: (c) => _getNodeInteractionsCompleter = c,
    );
  }

  @override
  Future<NodeHistoryPage> listNodeHistory(
    String identity, {
    Map<String, Object> filters = const {},
    String? cursor,
    int? limit,
  }) async {
    _assertConnected();
    return _sendRequest<NodeHistoryPage>(
      {
        'type': 'node_history.list',
        'project_id': _projectId,
        'identity': identity,
        'filters': filters,
        'cursor': ?cursor,
        'limit': ?limit,
      },
      slot: () => _listNodeHistoryCompleter,
      setSlot: (c) => _listNodeHistoryCompleter = c,
    );
  }

  @override
  Future<NodeExecutionDetail> getNodeExecution(String nodeRunId) async {
    _assertConnected();
    return _sendRequest<NodeExecutionDetail>(
      {
        'type': 'node_history.get',
        'project_id': _projectId,
        'node_run_id': nodeRunId,
      },
      slot: () => _getNodeExecutionCompleter,
      setSlot: (c) => _getNodeExecutionCompleter = c,
    );
  }

  @override
  Future<NodeHistoryStorage> getNodeHistoryStorage() async {
    _assertConnected();
    return _sendRequest<NodeHistoryStorage>(
      {'type': 'node_history.storage', 'project_id': _projectId},
      slot: () => _getNodeHistoryStorageCompleter,
      setSlot: (c) => _getNodeHistoryStorageCompleter = c,
    );
  }

  @override
  Future<NodeAnalytics> getNodeAnalytics(
    String identity, {
    Map<String, Object> filters = const {},
  }) async {
    _assertConnected();
    return _sendRequest<NodeAnalytics>(
      {
        'type': 'node_history.analytics',
        'project_id': _projectId,
        'identity': identity,
        'filters': filters,
      },
      slot: () => _getNodeAnalyticsCompleter,
      setSlot: (c) => _getNodeAnalyticsCompleter = c,
    );
  }

  @override
  Future<NodeComparison> compareNodeDefinitions(
    String identity,
    String hashA,
    String hashB, {
    Map<String, Object> filters = const {},
    int? minSample,
  }) async {
    _assertConnected();
    return _sendRequest<NodeComparison>(
      {
        'type': 'node_history.compare',
        'project_id': _projectId,
        'identity': identity,
        'hash_a': hashA,
        'hash_b': hashB,
        'filters': filters,
        'min_sample': ?minSample,
      },
      slot: () => _compareNodeDefinitionsCompleter,
      setSlot: (c) => _compareNodeDefinitionsCompleter = c,
    );
  }

  @override
  Future<NodeReplayLaunch> launchNodeReplay(
    String nodeRunId, {
    int? samples,
    String? patchPrompt,
    Map<String, String>? patchAssets,
  }) async {
    _assertConnected();
    final hasPatch = patchPrompt != null || (patchAssets?.isNotEmpty ?? false);
    return _sendRequest<NodeReplayLaunch>(
      {
        'type': 'node_history.replay',
        'project_id': _projectId,
        'node_run_id': nodeRunId,
        'samples': ?samples,
        if (hasPatch)
          'patch': {
            'prompt': ?patchPrompt,
            if (patchAssets != null && patchAssets.isNotEmpty)
              'assets': patchAssets,
          },
      },
      slot: () => _launchNodeReplayCompleter,
      setSlot: (c) => _launchNodeReplayCompleter = c,
    );
  }

  @override
  Future<NodeReplayComparison> getReplayComparison(String comparisonId) async {
    _assertConnected();
    return _sendRequest<NodeReplayComparison>(
      {
        'type': 'node_history.replay_comparison.get',
        'project_id': _projectId,
        'comparison_id': comparisonId,
      },
      slot: () => _getReplayComparisonCompleter,
      setSlot: (c) => _getReplayComparisonCompleter = c,
    );
  }

  @override
  Future<NodeReplayComparisonList> listReplayComparisons(
    String identity, {
    String? hashA,
    String? hashB,
  }) async {
    _assertConnected();
    return _sendRequest<NodeReplayComparisonList>(
      {
        'type': 'node_history.replay_comparisons.list',
        'project_id': _projectId,
        'identity': identity,
        'hash_a': ?hashA,
        'hash_b': ?hashB,
      },
      slot: () => _listReplayComparisonsCompleter,
      setSlot: (c) => _listReplayComparisonsCompleter = c,
    );
  }

  @override
  Future<PipelineAudit> getPipelineAudit({
    int? lastRuns,
    String? startedAfter,
    String? startedBefore,
  }) async => PipelineAudit.fromJson(
    await _requestAudit('pipeline_audit', {
      'type': 'pipeline_audit.get',
      'project_id': _projectId,
      'pipeline_id': _pipelineId,
      'last_runs': ?lastRuns,
      'started_after': ?startedAfter,
      'started_before': ?startedBefore,
    }),
  );

  @override
  Future<DeepAudit> planDeepAudit({
    required List<String> nodes,
    List<String> rejudge = const [],
    int? lastRuns,
  }) async {
    final reply = await _requestAudit('deep_audit_plan', {
      'type': 'deep_audit.plan',
      'project_id': _projectId,
      'pipeline_id': _pipelineId,
      'nodes': nodes,
      if (rejudge.isNotEmpty) 'rejudge': rejudge,
      'last_runs': ?lastRuns,
    });
    return DeepAudit.fromJson(reply['plan'] as Map<String, dynamic>);
  }

  @override
  Future<DeepAuditApproval> approveDeepAudit(
    String deepAuditId, {
    required List<String> drop,
    required int capTokens,
  }) async => DeepAuditApproval.fromJson(
    await _requestAudit('deep_audit_approval', {
      'type': 'deep_audit.approve',
      'project_id': _projectId,
      'deep_audit_id': deepAuditId,
      if (drop.isNotEmpty) 'drop': drop,
      'cap_tokens': capTokens,
    }),
  );

  @override
  Future<DeepAudit> getDeepAudit(String deepAuditId) async {
    final reply = await _requestAudit('deep_audit', {
      'type': 'deep_audit.get',
      'project_id': _projectId,
      'deep_audit_id': deepAuditId,
    });
    return DeepAudit.fromJson(reply['deep_audit'] as Map<String, dynamic>);
  }

  @override
  Future<DeepAuditList?> listDeepAudits() async {
    try {
      return DeepAuditList.fromJson(
        await _requestAudit('deep_audit_list', {
          'type': 'deep_audit.list',
          'project_id': _projectId,
          'pipeline_id': _pipelineId,
        }),
      );
    } on PipelineMonitorApiException catch (error) {
      if (error.isUnknownRequest) return null;
      rethrow;
    }
  }

  @override
  Future<AuditPatchPlan> planAuditPatches(
    String deepAuditId, {
    required List<String> verdictIds,
  }) => _requestPatchPlan('audit_patch_plan', {
    'type': 'audit_patches.plan',
    'deep_audit_id': deepAuditId,
    'verdict_ids': verdictIds,
  });

  @override
  Future<AuditPatchPlan> approveAuditPatches(
    String planId, {
    required List<String> drop,
    required int capTokens,
  }) => _requestPatchPlan('audit_patch_approval', {
    'type': 'audit_patches.approve',
    'plan_id': planId,
    if (drop.isNotEmpty) 'drop': drop,
    'cap_tokens': capTokens,
  });

  @override
  Future<AuditPatchPlan> getAuditPatchPlan(String planId) =>
      _requestPatchPlan('audit_patch_plan', {
        'type': 'audit_patches.get',
        'plan_id': planId,
      });

  Future<AuditPatchPlan> _requestPatchPlan(
    String replyType,
    Map<String, dynamic> payload,
  ) async {
    final reply = await _requestAudit(replyType, {
      ...payload,
      'project_id': _projectId,
    });
    return AuditPatchPlan.fromJson(reply['plan'] as Map<String, dynamic>);
  }

  @override
  Future<List<AuditPatch>?> listAuditPatches({
    String? deepAuditId,
    String? runId,
  }) async {
    try {
      final reply = await _requestAudit('audit_patches_list', {
        'type': 'audit_patches.list',
        'project_id': _projectId,
        'deep_audit_id': ?deepAuditId,
        'run_id': ?runId,
      });
      return AuditPatch.parseList(reply['audit_patches']);
    } on PipelineMonitorApiException catch (error) {
      if (error.isUnknownRequest) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _requestAudit(
    String replyType,
    Map<String, dynamic> payload,
  ) {
    final previous = _auditTurns[replyType] ?? Future<void>.value();
    final reply = previous.then((_) {
      _assertConnected();
      return _sendRequest<Map<String, dynamic>>(
        payload,
        slot: () => _auditReplies[replyType],
        setSlot: (completer) => completer == null
            ? _auditReplies.remove(replyType)
            : _auditReplies[replyType] = completer,
      );
    });
    _auditTurns[replyType] = reply.then<void>((_) {}, onError: (Object _) {});
    return reply;
  }

  @override
  Future<List<Incident>> listIncidents({String? runId}) async {
    _assertConnected();
    return _sendRequest<List<Incident>>(
      {
        'type': 'incidents.list',
        'run_id': ?runId,
      },
      slot: () => _listIncidentsCompleter,
      setSlot: (c) => _listIncidentsCompleter = c,
    );
  }

  @override
  Future<Incident> resolveIncident(int incidentId) async {
    _assertConnected();
    return _sendRequest<Incident>(
      {
        'type': 'incidents.resolve',
        'incident_id': incidentId,
      },
      slot: () => _resolveIncidentCompleter,
      setSlot: (c) => _resolveIncidentCompleter = c,
    );
  }

  @override
  Future<void> triggerRun() async {
    _assertConnected();
    return _sendRequest<void>(
      {
        'type': 'trigger_pipeline',
        'pipeline_id': _pipelineId,
      },
      slot: () => _triggerRunCompleter,
      setSlot: (c) => _triggerRunCompleter = c,
    );
  }

  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {
    _assertConnected();
    _sendFireAndForget({
      'type': 'hitl.get',
      'run_id': runId,
      'node_run_id': nodeRunId,
    });
  }

  @override
  Future<NodeThreadHistory> fetchThreadHistory(String runId, String nodeId) =>
      _requestThreadHistory(runId, nodeId, null);

  // REQ-UI-113 AC-002.
  @override
  Future<NodeThreadHistory> fetchScopedThreadHistory(
    String runId,
    String nodeId,
    String variableScope,
  ) =>
      _requestThreadHistory(runId, nodeId, variableScope);

  Future<NodeThreadHistory> _requestThreadHistory(
      String runId, String nodeId, String? variableScope) async {
    _assertConnected();
    // bug-005: the inspector's Thread tab and the bottom-panel output stream
    // each seed from this same replay for the same (run, node) on the same
    // frame. The success path resolves through one last-writer-wins completer
    // field, so the second call used to overwrite the first's completer and
    // pending-id, orphaning the first caller's future forever once the
    // server's single reply landed and nulled the field. Coalesce: an
    // identical in-flight request is reused rather than sent twice, so both
    // callers settle off the one reply.
    final inFlight = _fetchThreadHistoryCompleter;
    if (inFlight != null &&
        !inFlight.isCompleted &&
        _pendingThreadHistoryRunId == runId &&
        _pendingThreadHistoryNodeId == nodeId &&
        _pendingThreadHistoryScope == variableScope) {
      return inFlight.future;
    }
    _pendingThreadHistoryRunId = runId;
    _pendingThreadHistoryNodeId = nodeId;
    _pendingThreadHistoryScope = variableScope;
    return _sendRequest<NodeThreadHistory>(
      {
        'type': 'hitl.history',
        'run_id': runId,
        'node_id': nodeId,
        'variable_scope': ?variableScope,
      },
      slot: () => _fetchThreadHistoryCompleter,
      setSlot: (c) => _fetchThreadHistoryCompleter = c,
      onFailure: () {
        _pendingThreadHistoryNodeId = null;
        _pendingThreadHistoryRunId = null;
        _pendingThreadHistoryScope = null;
      },
    );
  }

  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'hitl.respond.message',
        'run_id': runId,
        'node_run_id': nodeRunId,
        'response': response,
        'turn_index': turnIndex,
      },
      slot: () => _respondToHitlMessageCompleter,
      setSlot: (c) => _respondToHitlMessageCompleter = c,
    );
  }

  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {
    _assertConnected();
    // bug-004: the server has no `hitl.get_draft` handler -- the request verb
    // it actually answers is `node_run.draft.get` (api.py:1004). The unhandled
    // verb used to fail silently AND uncorrelated, tripping the full completer
    // fan-out in the 'error' case below and failing every other in-flight
    // request (e.g. a concurrent `hitl.respond.message`).
    _sendFireAndForget({
      'type': 'node_run.draft.get',
      'run_id': runId,
      'node_run_id': nodeRunId,
    });
  }

  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId, {int turnIndex = 0}) =>
      _sendHitlAccept(runId, nodeRunId, turnIndex: turnIndex);

  @override
  Future<void> respondToHitlChoice(
    String runId,
    String nodeRunId,
    String choice, {
    int turnIndex = 0,
  }) =>
      _sendHitlAccept(runId, nodeRunId, turnIndex: turnIndex, choice: choice);

  Future<void> _sendHitlAccept(
    String runId,
    String nodeRunId, {
    required int turnIndex,
    String? choice,
  }) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'hitl.respond.accept',
        'run_id': runId,
        'node_run_id': nodeRunId,
        'turn_index': turnIndex,
        'selected_choice': ?choice,
      },
      slot: () => _respondToHitlAcceptCompleter,
      setSlot: (c) => _respondToHitlAcceptCompleter = c,
    );
  }

  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'hitl.review.decide',
        'run_id': runId,
        'node_run_id': nodeRunId,
        'decision': decision,
        if (feedback != null) 'feedback': feedback,
        'edited_output': ?editedOutput,
      },
      slot: () => _respondToHitlReviewDecideCompleter,
      setSlot: (c) => _respondToHitlReviewDecideCompleter = c,
    );
  }

  @override
  Future<List<ChatMessage>> getGlobalThread(String runId,
      {int cursor = 0}) async {
    _assertConnected();
    _pendingChatThreadRunId = runId;
    return _sendRequest<List<ChatMessage>>(
      {
        'type': 'chat.get_thread',
        'run_id': runId,
        'thread_key': 'global',
        'cursor': cursor,
        'page_size': 50,
      },
      slot: () => _getChatThreadCompleter,
      setSlot: (c) => _getChatThreadCompleter = c,
      onFailure: () => _pendingChatThreadRunId = null,
    );
  }

  @override
  Future<({int id, String createdAt})> postChatMessage(
      String runId, String body) async {
    _assertConnected();
    return _sendRequest<({int id, String createdAt})>(
      {
        'type': 'chat.post_message',
        'run_id': runId,
        'body': body,
      },
      slot: () => _postChatMessageCompleter,
      setSlot: (c) => _postChatMessageCompleter = c,
    );
  }

  @override
  Future<void> markChatRead(
      String runId, String threadKey, int lastSeenMessageId) async {
    _assertConnected();
    return _sendRequest<void>(
      {
        'type': 'chat.mark_read',
        'run_id': runId,
        'thread_key': threadKey,
        'last_seen_message_id': lastSeenMessageId,
      },
      slot: () => _markChatReadCompleter,
      setSlot: (c) => _markChatReadCompleter = c,
    );
  }

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async {
    _assertConnected();
    return _sendRequest<List<ChatThread>>(
      {
        'type': 'chat.list_threads',
        'run_id': runId,
      },
      slot: () => _listChatThreadsCompleter,
      setSlot: (c) => _listChatThreadsCompleter = c,
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _channel?.sink.close();
    _stateChangesController.close();
    _outputChunksController.close();
    _hitlPendingController.close();
    _hitlPromptChunksController.close();
    _draftUpdatesController.close();
    _runStateController.close();
    _runAuditController.close();
    _integrationChangedController.close();
    _chatMessagePostedController.close();
    _incidentCreatedController.close();
    _isConnected = false;
  }

  void _assertConnected([String message = 'WebSocketPipelineMonitorApiService not connected']) {
    if (_channel == null || !_isConnected) {
      throw PipelineMonitorApiException(message);
    }
  }

  // bug-002: correlation ids for one-shot requests.
  //
  // A server `error` frame used to be anonymous, so the only safe reading was
  // "one of my outstanding requests failed" and every completer had to be
  // failed. That turned an error genuinely caused by one request into a
  // spurious failure of every unrelated request that happened to be in flight
  // -- concretely, the Thread tab's `hitl.get_draft` being rejected failed the
  // bottom panel's simultaneous `hitl.respond.message`, which had actually
  // succeeded. Each request now carries an id the server echoes on its error
  // reply (`_send` in server/artalized_server/api.py), and only that request's
  // failure sink runs.
  int _requestSeq = 0;
  final Map<String, void Function(PipelineMonitorApiException error)>
      _errorSinksByRequestId = {};

  /// Sends a one-shot [payload] tagged with a correlation id and returns the
  /// future its response settles.
  ///
  /// [slot]/[setSlot] read and write the per-message-type completer field the
  /// response handler completes; keeping that wiring in one place is what lets
  /// every request site tag itself without repeating the bookkeeping.
  /// [onFailure] runs extra per-request cleanup (the pending-id fields two
  /// requests stash beside their completer).
  ///
  /// The sink unregisters itself once the request settles, whichever way it
  /// settles, so the map stays bounded by what is actually in flight.
  Future<T> _sendRequest<T>(
    Map<String, dynamic> payload, {
    required Completer<T>? Function() slot,
    required void Function(Completer<T>?) setSlot,
    void Function()? onFailure,
  }) {
    final completer = Completer<T>();
    setSlot(completer);
    final requestId = 'req-${_requestSeq++}';
    _errorSinksByRequestId[requestId] = (error) {
      // Only retract the slot if this request still owns it: a later request
      // of the same type has already replaced the field and must keep it.
      if (identical(slot(), completer)) setSlot(null);
      onFailure?.call();
      if (!completer.isCompleted) completer.completeError(error);
    };
    completer.future
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _errorSinksByRequestId.remove(requestId));
    _channel!.sink.add(jsonEncode({...payload, 'request_id': requestId}));
    return completer.future;
  }

  // bug-004: fire-and-forget variant of [_sendRequest] for a request whose
  // success arrives on a broadcast stream rather than settling a one-shot
  // completer (`fetchPrompt`'s `hitl.get_chunk` chunks, `fetchDraft`'s
  // `node_run.draft` / `draft_updated` pushes). It still tags a request id so
  // a server error correlates back to this request instead of falling through
  // to the full completer fan-out in the 'error' case and failing every other
  // unrelated in-flight request. There is no completer to fail, so the sink
  // just logs; it is removed on that error or, failing any reply at all,
  // after [_fireAndForgetSinkTimeout] so the map stays bounded.
  static const _fireAndForgetSinkTimeout = Duration(seconds: 30);

  final Map<String, bool> _mayAnswerByRun = {};

  @override
  bool mayAnswerRun(String runId) => _mayAnswerByRun[runId] ?? true;

  void _sendFireAndForget(Map<String, dynamic> payload) {
    final requestId = 'req-${_requestSeq++}';
    _errorSinksByRequestId[requestId] = (error) {
      developer.log(
        'Fire-and-forget request ${payload['type']} failed: ${error.message}',
        name: 'WebSocketPipelineMonitorApiService',
      );
    };
    Future.delayed(
      _fireAndForgetSinkTimeout,
      () => _errorSinksByRequestId.remove(requestId),
    );
    _channel!.sink.add(jsonEncode({...payload, 'request_id': requestId}));
  }

  Future<void> _subscribeProject(String projectId) async {
    _assertConnected();
    return _sendRequest<void>(
      {
        'type': 'runs.subscribe',
        'scope': 'project',
        'scope_id': projectId,
      },
      slot: () => _subscribeProjectCompleter,
      setSlot: (c) => _subscribeProjectCompleter = c,
    );
  }

  @override
  Future<void> subscribeRun(String runId) async {
    _assertConnected();
    final completer = Completer<void>();
    _pendingSubscriptionCompleters
        .putIfAbsent(('run', runId), () => <Completer<void>>[])
        .add(completer);
    _channel!.sink.add(jsonEncode({
      'type': 'runs.subscribe',
      'scope': 'run',
      'scope_id': runId,
    }));
    return completer.future;
  }

  @override
  Future<void> unsubscribeRun(String runId) async {
    _assertConnected();
    final completer = Completer<void>();
    _pendingUnsubscriptionCompleters
        .putIfAbsent(('run', runId), () => <Completer<void>>[])
        .add(completer);
    _channel!.sink.add(jsonEncode({
      'type': 'runs.unsubscribe',
      'scope': 'run',
      'scope_id': runId,
    }));
    return completer.future;
  }

  // REQ-UI-083: `run_id` and `project_id` are both required by the server
  // (`missing_field` without either); `project_id` comes from the connection's
  // own initialize() state rather than a parameter, mirroring listRuns above.
  @override
  Future<void> cancelRun(String runId) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'runs.cancel',
        'run_id': runId,
        'project_id': _projectId,
      },
      slot: () => _cancelRunCompleter,
      setSlot: (c) => _cancelRunCompleter = c,
    );
  }

  // REQ-SERVER-037: same `run_id` + `project_id` addressing as cancelRun
  // above. The resulting `run_state_changed{status: paused}` push refreshes
  // the monitor, so this method does not fetch anything itself.
  @override
  Future<void> pauseRun(String runId) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'runs.pause',
        'run_id': runId,
        'project_id': _projectId,
      },
      slot: () => _pauseRunCompleter,
      setSlot: (c) => _pauseRunCompleter = c,
    );
  }

  // REQ-SERVER-037: mirrors pauseRun above.
  @override
  Future<void> resumeRun(String runId) async {
    _assertConnected('Server disconnected');
    return _sendRequest<void>(
      {
        'type': 'runs.resume',
        'run_id': runId,
        'project_id': _projectId,
      },
      slot: () => _resumeRunCompleter,
      setSlot: (c) => _resumeRunCompleter = c,
    );
  }

  Future<void> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw PipelineMonitorApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    developer.log('ws connect $wsUrl', name: 'monitor.ws');
    _channel = WebSocketChannel.connect(Uri.parse(wsUrl));

    final authCompleter = Completer<void>();
    bool authenticated = false;

    _subscription = _channel!.stream.listen(
      (raw) {
        Map<String, dynamic> msg;
        try {
          msg = jsonDecode(raw as String) as Map<String, dynamic>;
        } catch (e) {
          developer.log('ws decode failed: $e — raw=$raw',
              name: 'monitor.ws');
          return;
        }
        developer.log('ws recv ${msg['type']}', name: 'monitor.ws');
        if (!authenticated) {
          if (msg['type'] == 'auth_ok') {
            authenticated = true;
            _isConnected = true;
            authCompleter.complete();
          } else if (msg['type'] == 'auth_error') {
            authCompleter.completeError(
              PipelineMonitorApiException(
                msg['error'] as String? ?? 'auth_error',
              ),
            );
          }
          return;
        }
        // Wrap routing so a parse/cast exception in any per-type handler
        // does not silently poison the stream and leave in-flight requests
        // hanging forever. Without this guard, a single bad fromJson
        // surfaces only as a stuck spinner with no error path.
        try {
          _routeMessage(msg);
        } catch (e, stack) {
          developer.log(
              'ws route failed for ${msg['type']}: $e\n$stack',
              name: 'monitor.ws');
          _failPendingCompleters(
            PipelineMonitorApiException(
              'Failed to parse ${msg['type']} response: $e',
            ),
          );
        }
      },
      onError: (Object error) {
        _isConnected = false;
        if (!authCompleter.isCompleted) {
          authCompleter.completeError(error);
        }
        _failPendingCompleters(error);
      },
      onDone: () {
        _isConnected = false;
        if (!authCompleter.isCompleted) {
          authCompleter.completeError(
            PipelineMonitorApiException('WebSocket closed before auth'),
          );
        }
        _failPendingCompleters(
          PipelineMonitorApiException('WebSocket connection closed'),
        );
      },
    );

    _channel!.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    await authCompleter.future;
  }

  void _routeMessage(Map<String, dynamic> msg) {
    // The Artalized server is asymmetric about request vs response types:
    // requests use dotted names (`runs.list`, `runs.get`, `runs.dag`),
    // responses use underscored / shorter names (`runs_list`, `run`,
    // `run_dag`). Match the response side here so the awaited completers
    // actually resolve (an earlier client release routed on the request
    // names and hung indefinitely on every monitor screen).
    switch (msg['type'] as String?) {
      case 'runs_list':
        _listRunsCompleter?.complete(
          (msg['runs'] as List<dynamic>)
              .map((r) => PipelineRun.fromJson(r as Map<String, dynamic>))
              .toList(),
        );
        _listRunsCompleter = null;
      case 'run_dag':
        final dag = msg['dag'] as Map<String, dynamic>;
        final dagRunId = dag['run_id'] as String;
        final dagKey = _dagKey(dagRunId, dag['variable_scope'] as String?);
        _getDagCompleters.remove(dagKey)?.complete(DagSnapshot.fromJson(dag));
      case 'run_usage':
        _getRunUsageLedgerCompleter?.complete(RunUsageLedger.fromJson(msg));
        _getRunUsageLedgerCompleter = null;
      case 'run_interactions':
        _getNodeInteractionsCompleter?.complete(NodeInteractions.fromJson(msg));
        _getNodeInteractionsCompleter = null;
      case 'node_history':
        _listNodeHistoryCompleter?.complete(NodeHistoryPage.fromJson(msg));
        _listNodeHistoryCompleter = null;
      case 'node_history_execution':
        _getNodeExecutionCompleter?.complete(NodeExecutionDetail.fromJson(msg));
        _getNodeExecutionCompleter = null;
      case 'node_history_storage':
        _getNodeHistoryStorageCompleter?.complete(
          NodeHistoryStorage.fromJson(msg),
        );
        _getNodeHistoryStorageCompleter = null;
      case 'node_history_analytics':
        _getNodeAnalyticsCompleter?.complete(NodeAnalytics.fromJson(msg));
        _getNodeAnalyticsCompleter = null;
      case 'node_history_comparison':
        _compareNodeDefinitionsCompleter?.complete(
          NodeComparison.fromJson(msg),
        );
        _compareNodeDefinitionsCompleter = null;
      case 'node_history_replay':
        _launchNodeReplayCompleter?.complete(NodeReplayLaunch.fromJson(msg));
        _launchNodeReplayCompleter = null;
      case 'node_history_replay_comparison':
        _getReplayComparisonCompleter?.complete(
          NodeReplayComparison.fromJson(msg),
        );
        _getReplayComparisonCompleter = null;
      case 'node_history_replay_comparisons':
        _listReplayComparisonsCompleter?.complete(
          NodeReplayComparisonList.fromJson(msg),
        );
        _listReplayComparisonsCompleter = null;
      case final String type when _auditReplies.containsKey(type):
        _auditReplies.remove(type)!.complete(msg);
      case 'run':
        // REQ-PIPELINE-057: the server's runs.get now returns each node_run's
        // captured `output` + `output_detail`. Parse them into structured
        // NodeOutput entries so completed/historical nodes render their real
        // output (live in-progress output still arrives via node.output_chunk
        // and is layered on top in the controller). Nodes with no recorded
        // output are omitted so the detail pane can state so explicitly.
        // REQ-UI-036: cache the per-node-run timeline + resolved inputs from
        // the same payload so getNodeRunDetails can return them without a
        // second round-trip.
        final runPayload = msg['run'];
        _lastRunPayload = runPayload is Map<String, dynamic> ? runPayload : null;
        _lastNodeRunDetails = runPayload is Map<String, dynamic>
            ? parseNodeRunDetails(runPayload)
            : const {};
        _lastRunUsageTotal = runPayload is Map<String, dynamic>
            ? parseRunUsageTotal(runPayload)
            : null;
        _lastRunAudit = runPayload is Map<String, dynamic>
            ? RunAuditSnapshot.fromRunPayload(runPayload)
            : RunAuditSnapshot.empty;
        _getNodeOutputsCompleter?.complete(_parseNodeOutputs(msg));
        _getNodeOutputsCompleter = null;
      case 'node_run_state_changed':
        if (!_stateChangesController.isClosed) {
          _stateChangesController.add(DagNodeStateChange.fromJson(msg));
        }
      case 'node.output_chunk':
        if (!_outputChunksController.isClosed) {
          _outputChunksController.add(NodeOutputChunk.fromJson(msg));
        }
      case 'pipeline_triggered':
        _triggerRunCompleter?.complete();
        _triggerRunCompleter = null;
      case 'hitl.pending':
        if (!_hitlPendingController.isClosed) {
          _hitlPendingController.add(HitlPendingItem.fromJson(msg));
        }
      case 'hitl.get_chunk':
        if (!_hitlPromptChunksController.isClosed) {
          _hitlPromptChunksController.add(HitlPromptChunk.fromJson(msg));
        }
      case 'hitl.history':
        // REQ-UI-050 AC-016: full conversation replay for the unified thread
        // screen. Resolve the in-flight request only when the echoed node id
        // AND run id both match, so a late response for a previously-open
        // thread -- or, per bug-006, a previously-selected RUN whose node ids
        // collide with the newly-selected run's (nodes share ids across runs
        // of the same pipeline) -- is ignored rather than settling the
        // current caller's completer with the wrong run's transcript. The
        // response also carries the resolved `node_run_id`, threaded through
        // so the controller can drive the open turn's input controls
        // (bug-001).
        final responseNodeId = msg['node_id'] as String?;
        final responseRunId = msg['run_id'] as String?;
        if ((responseNodeId == null || responseNodeId == _pendingThreadHistoryNodeId) &&
            (responseRunId == null || responseRunId == _pendingThreadHistoryRunId)) {
          _fetchThreadHistoryCompleter?.complete(NodeThreadHistory.fromJson(msg));
          _fetchThreadHistoryCompleter = null;
          _pendingThreadHistoryNodeId = null;
          _pendingThreadHistoryRunId = null;
        }
      case 'hitl.draft':
        // No current server handler sends this type (the real initial-read
        // response is `node_run.draft` below) -- kept as a defensive no-op
        // case for a legacy/future server that does. A null `draft` field
        // means no draft has been published yet — no event emitted so the
        // placeholder stays visible (AC-003).
        final draftJson = msg['draft'] as Map<String, dynamic>?;
        if (draftJson != null && !_draftUpdatesController.isClosed) {
          final nodeRunId = msg['node_run_id'] as String;
          _draftUpdatesController
              .add(HitlDraft.fromJson(draftJson, nodeRunId: nodeRunId));
        }
      case 'draft_updated':
        // Live push from the server when the agent publishes or revises the
        // draft mid-dialogue (REQ-SERVER-022 AC-002). Always carries a draft.
        final draftJson = msg['draft'] as Map<String, dynamic>?;
        if (draftJson != null && !_draftUpdatesController.isClosed) {
          final nodeRunId = msg['node_run_id'] as String;
          _draftUpdatesController
              .add(HitlDraft.fromJson(draftJson, nodeRunId: nodeRunId));
        }
      case 'hitl.respond.message_ok':
        _respondToHitlMessageCompleter?.complete();
        _respondToHitlMessageCompleter = null;
      case 'hitl.respond.accept_ok':
        _respondToHitlAcceptCompleter?.complete();
        _respondToHitlAcceptCompleter = null;
      case 'hitl.review.decide_ok':
        _respondToHitlReviewDecideCompleter?.complete();
        _respondToHitlReviewDecideCompleter = null;
      case 'node_run.draft':
        final draftPayload = msg['draft'];
        final hasDraft = draftPayload != null;
        _fetchDraftCompleter?.complete(hasDraft);
        _fetchDraftCompleter = null;
        // When the server includes full draft content, emit it so the
        // Draft Output Panel can render it without a separate request.
        final draftNodeRunId =
            msg['node_run_id'] as String? ?? _pendingFetchDraftNodeRunId;
        _pendingFetchDraftNodeRunId = null;
        if (hasDraft &&
            draftNodeRunId != null &&
            draftPayload is Map<String, dynamic> &&
            !_draftUpdatesController.isClosed) {
          _draftUpdatesController
              .add(HitlDraft.fromJson(draftPayload, nodeRunId: draftNodeRunId));
        }
      case 'run_state_changed':
        if (!_runStateController.isClosed) {
          _runStateController.add(RunStatusChange(
            runId: msg['run_id'] as String,
            status: msg['status'] as String,
            // REQ-UI-023 FB-009: server includes failure_reason on every
            // broadcast (NULL when the run has not failed). Surface it so
            // the monitor controller can render a failure banner with the
            // engine's exact error text.
            failureReason: msg['failure_reason'] as String?,
            failureKind: msg['failure_kind'] as String?,
            endStatus: msg['end_status'] as String?,
            endMessage: msg['end_message'] as String?,
          ));
        }
      case 'run_audit_changed':
        final change = RunAuditChange.tryParse(msg);
        if (change != null && !_runAuditController.isClosed) {
          _runAuditController.add(change);
        }
      case 'node_run.integration_changed':
        final changedRunId = msg['run_id'];
        if (changedRunId is String && !_integrationChangedController.isClosed) {
          _integrationChangedController.add(changedRunId);
        }
      case 'runs_subscribed':
        final scope = msg['scope'] as String?;
        final scopeId = msg['scope_id'] as String?;
        if (scope == 'project') {
          _subscribeProjectCompleter?.complete();
          _subscribeProjectCompleter = null;
        } else if (scope != null && scopeId != null) {
          final canAnswer = msg['can_answer'];
          if (scope == 'run' && canAnswer is bool) {
            _mayAnswerByRun[scopeId] = canAnswer;
          }
          final queue = _pendingSubscriptionCompleters[(scope, scopeId)];
          if (queue != null && queue.isNotEmpty) {
            queue.removeAt(0).complete();
            if (queue.isEmpty) {
              _pendingSubscriptionCompleters.remove((scope, scopeId));
            }
          }
        }
      case 'runs_unsubscribed':
        final scope = msg['scope'] as String?;
        final scopeId = msg['scope_id'] as String?;
        if (scope != null && scopeId != null) {
          final queue = _pendingUnsubscriptionCompleters[(scope, scopeId)];
          if (queue != null && queue.isNotEmpty) {
            queue.removeAt(0).complete();
            if (queue.isEmpty) {
              _pendingUnsubscriptionCompleters.remove((scope, scopeId));
            }
          }
        }
      // ── Run control (REQ-UI-083) ───────────────────────────────────────

      case 'runs.cancel_ok':
        // The server treats an already-terminal run as a no-op success and
        // echoes its existing status rather than always `cancelled` -- the
        // completer resolves on receipt regardless of that status.
        _cancelRunCompleter?.complete();
        _cancelRunCompleter = null;

      case 'runs.pause_ok':
        _pauseRunCompleter?.complete();
        _pauseRunCompleter = null;

      case 'runs.resume_ok':
        _resumeRunCompleter?.complete();
        _resumeRunCompleter = null;

      // ── Incidents (REQ-SERVER-028) ────────────────────────────────────

      case 'incidents_list':
        _listIncidentsCompleter?.complete(
          (msg['incidents'] as List<dynamic>? ?? const [])
              .map((i) => Incident.fromJson(i as Map<String, dynamic>))
              .toList(growable: false),
        );
        _listIncidentsCompleter = null;
      case 'incident_resolved':
        _resolveIncidentCompleter?.complete(
          Incident.fromJson(msg['incident'] as Map<String, dynamic>),
        );
        _resolveIncidentCompleter = null;
      case 'incident_created':
        // Unsolicited broadcast sent to every authenticated connection when
        // the server first records an incident row. Forwarded so the monitor
        // can merge it into the selected run's incident list live (bug-004).
        if (!_incidentCreatedController.isClosed) {
          _incidentCreatedController.add(
            Incident.fromJson(msg['incident'] as Map<String, dynamic>),
          );
        }

      // ── Chat (REQ-UI-039 / REQ-SERVER-020) ────────────────────────────

      case 'chat.thread':
        if (_getChatThreadCompleter != null) {
          final runId = _pendingChatThreadRunId ?? '';
          final raw = msg['messages'] as List<dynamic>? ?? const [];
          _getChatThreadCompleter!.complete(
            raw
                .map((m) =>
                    ChatMessage.fromJson(m as Map<String, dynamic>, runId))
                .toList(growable: false),
          );
          _getChatThreadCompleter = null;
          _pendingChatThreadRunId = null;
        }
      case 'chat.message_posted':
        if (_postChatMessageCompleter != null) {
          final id = (msg['id'] as num).toInt();
          final createdAt = msg['created_at'] as String? ?? '';
          _postChatMessageCompleter!
              .complete((id: id, createdAt: createdAt));
          _postChatMessageCompleter = null;
        }
      case 'chat.read_marked':
        _markChatReadCompleter?.complete();
        _markChatReadCompleter = null;
      case 'chat.threads':
        if (_listChatThreadsCompleter != null) {
          final raw = msg['threads'] as List<dynamic>? ?? const [];
          _listChatThreadsCompleter!.complete(
            raw
                .map((t) => ChatThread.fromJson(t as Map<String, dynamic>))
                .toList(growable: false),
          );
          _listChatThreadsCompleter = null;
        }
      case 'chat_message_posted':
        if (!_chatMessagePostedController.isClosed) {
          _chatMessagePostedController
              .add(ChatMessagePosted.fromJson(msg));
        }

      case 'error':
        final message = msg['message'] as String? ?? 'error';
        final error = PipelineMonitorApiException(
          message,
          code: msg['code'] as String?,
          field: msg['field'] as String?,
        );
        // bug-002: a correlated error belongs to exactly one request. Failing
        // only that request is the whole point -- the fan-out below is the
        // fallback for an error frame that names no request (a connection-level
        // rejection, or a server that predates the echo).
        final requestId = msg['request_id'] as String?;
        if (requestId != null) {
          final sink = _errorSinksByRequestId.remove(requestId);
          if (sink != null) {
            sink(error);
            return;
          }
        }
        _listRunsCompleter?.completeError(error);
        _listRunsCompleter = null;
        for (final pending in _getDagCompleters.values.toList()) {
          if (!pending.isCompleted) pending.completeError(error);
        }
        _getDagCompleters.clear();
        _listNodeHistoryCompleter?.completeError(error);
        _listNodeHistoryCompleter = null;
        _getNodeExecutionCompleter?.completeError(error);
        _getNodeExecutionCompleter = null;
        _getNodeHistoryStorageCompleter?.completeError(error);
        _getNodeHistoryStorageCompleter = null;
        _getNodeAnalyticsCompleter?.completeError(error);
        _getNodeAnalyticsCompleter = null;
        _compareNodeDefinitionsCompleter?.completeError(error);
        _compareNodeDefinitionsCompleter = null;
        _failAuditRequests(error);
        _launchNodeReplayCompleter?.completeError(error);
        _launchNodeReplayCompleter = null;
        _getReplayComparisonCompleter?.completeError(error);
        _getReplayComparisonCompleter = null;
        _listReplayComparisonsCompleter?.completeError(error);
        _listReplayComparisonsCompleter = null;
        _getNodeOutputsCompleter?.completeError(error);
        _getNodeOutputsCompleter = null;
        _triggerRunCompleter?.completeError(error);
        _triggerRunCompleter = null;
        _respondToHitlMessageCompleter?.completeError(error);
        _respondToHitlMessageCompleter = null;
        _respondToHitlAcceptCompleter?.completeError(error);
        _respondToHitlAcceptCompleter = null;
        _respondToHitlReviewDecideCompleter?.completeError(error);
        _respondToHitlReviewDecideCompleter = null;
        _fetchDraftCompleter?.completeError(error);
        _fetchDraftCompleter = null;
        _fetchThreadHistoryCompleter?.completeError(error);
        _fetchThreadHistoryCompleter = null;
        _pendingThreadHistoryNodeId = null;
        _pendingThreadHistoryRunId = null;
        _getChatThreadCompleter?.completeError(error);
        _getChatThreadCompleter = null;
        _pendingChatThreadRunId = null;
        _postChatMessageCompleter?.completeError(error);
        _postChatMessageCompleter = null;
        _markChatReadCompleter?.completeError(error);
        _markChatReadCompleter = null;
        _listIncidentsCompleter?.completeError(error);
        _listIncidentsCompleter = null;
        _resolveIncidentCompleter?.completeError(error);
        _resolveIncidentCompleter = null;
        _cancelRunCompleter?.completeError(error);
        _cancelRunCompleter = null;
        _pauseRunCompleter?.completeError(error);
        _pauseRunCompleter = null;
        _resumeRunCompleter?.completeError(error);
        _resumeRunCompleter = null;
        _subscribeProjectCompleter?.completeError(error);
        _subscribeProjectCompleter = null;
        _failSubscriptionCompleters(error);
    }
  }

  // REQ-PIPELINE-057: parse the `runs.get` (`run`) response's node_runs list
  // into structured NodeOutput entries keyed by the DAG node id. The DAG
  // snapshot keys nodes by short_id, so prefer it (matching DagNodeStateChange)
  // and fall back to node_id for legacy rows where node_id IS the short id.
  // Nodes without recorded output are omitted so the detail pane can render its
  // explicit no-output state.
  Map<String, NodeOutput> _parseNodeOutputs(Map<String, dynamic> msg) {
    final run = msg['run'];
    if (run is! Map<String, dynamic>) {
      return const {};
    }
    final nodeRuns = run['node_runs'];
    if (nodeRuns is! List) {
      return const {};
    }
    final result = <String, NodeOutput>{};
    final runId = run['id'] as String?;
    for (final entry in nodeRuns) {
      if (entry is! Map<String, dynamic>) {
        continue;
      }
      // REQ-PIPELINE-030 AC-010 / bug-015: this map is keyed by DAG node id, so
      // it takes only the invoking pipeline's own node runs. A subpipeline node
      // run sharing an id would otherwise render its output under the parent's
      // node — the same mis-attribution as the detail parse. A payload with no
      // run id cannot classify, so nothing is dropped in that case.
      if (runId != null && !jsonBelongsToRunScope(entry, runId)) {
        continue;
      }
      final output = parseNodeRunOutput(entry);
      if (output == null) {
        continue;
      }
      // Key the output under BOTH the short id and the raw storage node_id
      // (a UUID when the node declares a `uuid:` sibling). The DAG node the
      // detail pane looks up by can be keyed either way depending on the
      // snapshot's vintage: a fresh snapshot / live-YAML merge uses the short
      // id, but a stale snapshot captured before the short-id backfill
      // (REQ-PIPELINE-029) keys nodes by their UUID. A row that omits
      // `short_id` entirely can only be resolved by its UUID. Indexing under
      // every recorded id guarantees `nodeOutputs[node.id]` resolves in all
      // three cases, so a completed node's persisted output renders instead of
      // "This node produced no output." (REQ-UI-058 AC-001).
      final shortId = entry['short_id'] as String?;
      final nodeId = entry['node_id'] as String?;
      if (shortId != null && shortId.isNotEmpty) {
        result[shortId] = output;
      }
      if (nodeId != null && nodeId.isNotEmpty) {
        result.putIfAbsent(nodeId, () => output);
      }
    }
    return result;
  }

  void _failAuditRequests(Object error) {
    final pending = _auditReplies.values.toList();
    _auditReplies.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
    }
  }

  void _failPendingCompleters(Object error) {
    _failAuditRequests(error);
    _listRunsCompleter?.completeError(error);
    _listRunsCompleter = null;
    for (final pending in _getDagCompleters.values.toList()) {
      if (!pending.isCompleted) pending.completeError(error);
    }
    _getDagCompleters.clear();
    _launchNodeReplayCompleter?.completeError(error);
    _launchNodeReplayCompleter = null;
    _getReplayComparisonCompleter?.completeError(error);
    _getReplayComparisonCompleter = null;
    _listReplayComparisonsCompleter?.completeError(error);
    _listReplayComparisonsCompleter = null;
    _getNodeOutputsCompleter?.completeError(error);
    _getNodeOutputsCompleter = null;
    _triggerRunCompleter?.completeError(error);
    _triggerRunCompleter = null;
    _respondToHitlMessageCompleter?.completeError(error);
    _respondToHitlMessageCompleter = null;
    _respondToHitlAcceptCompleter?.completeError(error);
    _respondToHitlAcceptCompleter = null;
    _fetchDraftCompleter?.completeError(error);
    _fetchDraftCompleter = null;
    _fetchThreadHistoryCompleter?.completeError(error);
    _fetchThreadHistoryCompleter = null;
    _pendingThreadHistoryNodeId = null;
    _pendingThreadHistoryRunId = null;
    _getChatThreadCompleter?.completeError(error);
    _getChatThreadCompleter = null;
    _pendingChatThreadRunId = null;
    _postChatMessageCompleter?.completeError(error);
    _postChatMessageCompleter = null;
    _markChatReadCompleter?.completeError(error);
    _markChatReadCompleter = null;
    _listIncidentsCompleter?.completeError(error);
    _listIncidentsCompleter = null;
    _resolveIncidentCompleter?.completeError(error);
    _resolveIncidentCompleter = null;
    _cancelRunCompleter?.completeError(error);
    _cancelRunCompleter = null;
    _pauseRunCompleter?.completeError(error);
    _pauseRunCompleter = null;
    _resumeRunCompleter?.completeError(error);
    _resumeRunCompleter = null;
    _subscribeProjectCompleter?.completeError(error);
    _subscribeProjectCompleter = null;
    _failSubscriptionCompleters(error);
  }

  void _failSubscriptionCompleters(Object error) {
    for (final queue in _pendingSubscriptionCompleters.values) {
      for (final c in queue) {
        if (!c.isCompleted) c.completeError(error);
      }
    }
    _pendingSubscriptionCompleters.clear();
    for (final queue in _pendingUnsubscriptionCompleters.values) {
      for (final c in queue) {
        if (!c.isCompleted) c.completeError(error);
      }
    }
    _pendingUnsubscriptionCompleters.clear();
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}
