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

import 'package:web_socket_channel/web_socket_channel.dart';

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import '../models/node_overlay.dart';
import '../models/review_report.dart';
import '../models/stub_run_report.dart';
import 'pipeline_editor_api_service.dart';

class WebSocketPipelineEditorApiService implements PipelineEditorApiService {
  WebSocketPipelineEditorApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  // bug-011: the server used to run a full stub-run of the pipeline (a
  // Python interpreter cold start plus a stubbed execution) before replying
  // to `pipeline.read` at all, which routinely exceeded this 10s budget for
  // an agent-heavy pipeline and surfaced as "Server did not respond in
  // time" -- the editor never opened. The server now replies immediately
  // and delivers `stub_run_warning` as an asynchronous follow-up
  // (`pipeline.stub_run_warning`) on this same connection. Since each call
  // opens and closes its own connection (see `_withAuth`), the follow-up
  // has only a short grace window to arrive before the connection closes;
  // missing that window means no warning for this open, never an error --
  // the warning is advisory-only (AC-010 never blocks) and was already
  // best-effort before this fix.
  static const _stubRunWarningGrace = Duration(seconds: 2);

  @override
  Future<PipelineReadResult> readPipeline(
      String workspace, String pipelineConfig) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.read',
        'workspace': workspace,
        'pipeline_config': pipelineConfig,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.read_ok' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(response['message'] as String);
      }
      String? stubRunWarning;
      try {
        final warning = await messages
            .firstWhere((msg) => msg['type'] == 'pipeline.stub_run_warning')
            .timeout(_stubRunWarningGrace);
        stubRunWarning = warning['stub_run_warning'] as String?;
      } on TimeoutException {
        // The stub run is still in flight; this open simply shows no
        // warning rather than waiting for it.
      }
      return PipelineReadResult(
        yaml: response['yaml'] as String,
        stubRunWarning: stubRunWarning,
        readOnly: response['read_only'] as bool? ?? false,
        readOnlyReason: response['read_only_reason'] as String?,
        prefabTypes: _parsePrefabTypes(response['prefab_types']),
        nodeOverlays: NodeOverlay.parseByNode(response['node_overlays']),
      );
    });
  }

  static Map<String, String> _parsePrefabTypes(Object? raw) {
    final prefabTypes = <String, String>{};
    if (raw is Map) {
      raw.forEach((nodeId, resolvedType) {
        if (nodeId is String && resolvedType is String) {
          prefabTypes[nodeId] = resolvedType;
        }
      });
    }
    return prefabTypes;
  }

  @override
  Future<List<BindingCopyTarget>> bindingCopyTargets(
    String workspace,
    String sourcePipelineConfig,
  ) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.bindings.copy_targets',
        'workspace': workspace,
        'pipeline_config': sourcePipelineConfig,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.bindings.copy_targets' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(
          response['message'] as String,
          code: response['code'] as String?,
        );
      }
      return (response['targets'] as List<dynamic>? ?? const [])
          .map((raw) => raw as Map<String, dynamic>)
          .map((t) => BindingCopyTarget(
                profile: t['profile'] as String,
                path: t['path'] as String,
                exists: t['exists'] as bool? ?? false,
              ))
          .toList();
    });
  }

  @override
  Future<List<String>> copyBindings(
    String workspace,
    String sourcePipelineConfig,
  ) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.bindings.copy',
        'workspace': workspace,
        'pipeline_config': sourcePipelineConfig,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.bindings.copy_ok' ||
                msg['type'] == 'pipeline.bindings.copy_error' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] != 'pipeline.bindings.copy_ok') {
        throw PipelineEditorApiException(
          response['message'] as String,
          code: response['code'] as String?,
        );
      }
      return (response['written'] as List<dynamic>? ?? const [])
          .map((path) => path as String)
          .toList();
    });
  }

  @override
  Future<String?> writePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.write',
        'workspace': workspace,
        'pipeline_config': pipelineConfig,
        'yaml': yaml,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.write_ok' ||
                msg['type'] == 'pipeline.write_error' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'pipeline.write_error' ||
          response['type'] == 'error') {
        throw PipelineEditorApiException(
          response['message'] as String,
          code: response['code'] as String?,
        );
      }
      // bug-013: the server used to run stub-coverage generation plus a full
      // stub-run of the pipeline before replying to `pipeline.write` at all
      // -- two more subprocess cold starts stacked on the write itself,
      // measured at ~11.8s on the baseline pipeline. The server now replies
      // immediately once the file is on disk and delivers
      // `pipeline.stub_run_warning` as an asynchronous follow-up on this
      // same connection, exactly like the read path above. Missing the
      // grace window means no warning for this save, never an error -- the
      // warning is advisory-only (AC-010 never blocks) and was already
      // best-effort before this fix.
      String? stubRunWarning;
      try {
        final warning = await messages
            .firstWhere((msg) => msg['type'] == 'pipeline.stub_run_warning')
            .timeout(_stubRunWarningGrace);
        stubRunWarning = warning['stub_run_warning'] as String?;
      } on TimeoutException {
        // The stub run is still in flight; this save simply shows no
        // warning rather than waiting for it.
      }
      return stubRunWarning;
    });
  }

  @override
  Future<PipelineValidationResult> validatePipeline(
      String workspace, String pipelineConfig, String yaml) async {
    return _withAuth<PipelineValidationResult>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'pipeline.validate',
        'workspace': workspace,
        'pipeline_config': pipelineConfig,
        'yaml': yaml,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'pipeline.validate_ok' ||
                msg['type'] == 'pipeline.validate_error' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'pipeline.validate_ok') {
        return const PipelineValidationResult(valid: true);
      }
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(
          response['message'] as String,
          code: response['code'] as String?,
        );
      }
      return PipelineValidationResult(
        valid: false,
        message: response['message'] as String?,
        code: response['code'] as String?,
      );
    });
  }

  @override
  Future<ReviewReport?> reviewPipeline(
      String workspace, String pipelineConfig) async {
    return _withAuth<ReviewReport?>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'review_pipeline',
        'workspace': workspace,
        'pipeline_config': pipelineConfig,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'review_pipeline' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 30));
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(response['message'] as String);
      }
      final raw = response['report'];
      if (raw is! Map<String, dynamic>) return null;
      return ReviewReport.fromJson(raw);
    });
  }

  @override
  Future<StubRunReport?> stubRunPipeline(
      String workspace, String pipelineConfig) async {
    return _withAuth<StubRunReport?>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'stub_run_pipeline',
        'workspace': workspace,
        'pipeline_config': pipelineConfig,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'stub_run_pipeline' || msg['type'] == 'error',
          )
          // The server's own subprocess invocation carries a 60s timeout
          // (`_invoke_stub_run_cli`); this client-side timeout is kept
          // comfortably above that so a legitimately-slow-but-completing
          // stub run is never mistaken here for a hung connection.
          .timeout(const Duration(seconds: 65));
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(response['message'] as String);
      }
      final raw = response['report'];
      if (raw is! Map<String, dynamic>) return null;
      return StubRunReport.fromJson(raw);
    });
  }

  @override
  Future<WorkspaceBrowseResult> browseWorkspace(
      String projectId, String path) async {
    return _withAuth<WorkspaceBrowseResult>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'workspace.browse',
        'project_id': projectId,
        'path': path,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'workspace.browse' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        throw PipelineEditorApiException(response['message'] as String);
      }
      final rawEntries = response['entries'] as List<dynamic>;
      final entries = rawEntries
          .cast<Map<String, dynamic>>()
          .map((e) => WorkspaceEntry(
                name: e['name'] as String,
                kind: e['kind'] as String,
              ))
          .toList();
      return WorkspaceBrowseResult(
        path: response['path'] as String,
        entries: entries,
      );
    });
  }

  @override
  Future<Map<String, String>> readArtializedModels(String workspace) async {
    return _withAuth<Map<String, String>>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'workspace.artalized_config',
        'workspace': workspace,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'workspace.artalized_config' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        return {};
      }
      final raw = response['models'];
      if (raw is! Map) return {};
      return raw.cast<String, String>();
    });
  }

  @override
  Future<Map<String, String>> readArtializedConfigKeys(String workspace) async {
    return _withAuth<Map<String, String>>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'workspace.artalized_config',
        'workspace': workspace,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'workspace.artalized_config' ||
                msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        return {};
      }
      final raw = response['config_keys'];
      if (raw is! Map) return {};
      return raw.cast<String, String>();
    });
  }

  @override
  Future<List<ContractInfo>> readWorkspaceContracts(String workspace) async {
    return _withAuth<List<ContractInfo>>((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'list_contracts',
        'workspace': workspace,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'contracts_list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      if (response['type'] == 'error') {
        return [];
      }
      final raw = response['contracts'];
      if (raw is! List) return [];
      return raw
          .cast<Map<String, dynamic>>()
          .map((c) => ContractInfo(
                name: c['name'] as String,
                description: c['description'] as String? ?? '',
              ))
          .toList();
    });
  }

  // bug-013: `_withAuth` used to open a brand-new WebSocket plus pay a
  // `resume` auth round-trip for every single API call -- read, write,
  // browse and contracts-list each paid connect-plus-auth on top of their
  // own request, dominating the editor's per-operation latency once the
  // stub-run fixes above removed the larger cost. One authenticated
  // connection is now held for the service's lifetime and reused across
  // calls; a call that finds the held connection gone (closed by the server,
  // dropped by the network) reconnects once and retries transparently.
  Future<_AuthedConnection>? _connectionFuture;

  Future<_AuthedConnection> _connect() async {
    final token = _authController.token;
    if (token == null) {
      throw PipelineEditorApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();

    try {
      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));

      final authResult = await messages
          .firstWhere(
            (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(const Duration(seconds: 10));
      if (authResult['type'] == 'auth_error') {
        await channel.sink.close();
        throw PipelineEditorApiException(authResult['error'] as String);
      }
      return _AuthedConnection(channel: channel, messages: messages);
    } on TimeoutException {
      await channel.sink.close();
      throw PipelineEditorApiException('Server did not respond in time');
    }
  }

  Future<T> _withAuth<T>(
    Future<T> Function(
      WebSocketChannel channel,
      Stream<Map<String, dynamic>> messages,
    ) callback, {
    bool isRetry = false,
  }) async {
    _connectionFuture ??= _connect();
    final _AuthedConnection connection;
    try {
      connection = await _connectionFuture!;
    } catch (error) {
      // The held connection never came up; drop it so the next call tries
      // fresh rather than replaying the same failed future forever.
      _connectionFuture = null;
      rethrow;
    }

    try {
      return await callback(connection.channel, connection.messages);
    } on TimeoutException {
      throw PipelineEditorApiException('Server did not respond in time');
    } catch (error) {
      // A closed/dropped connection surfaces here as a WebSocketChannelException
      // or a broadcast-stream-done error from the callback's `firstWhere`.
      // Reconnect once and retry the whole call transparently -- the caller
      // never has to know the held session needed replacing.
      if (!isRetry && connection.channel.closeCode != null) {
        _connectionFuture = null;
        return _withAuth(callback, isRetry: true);
      }
      rethrow;
    }
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}

/// One authenticated WebSocket connection held across calls by
/// [WebSocketPipelineEditorApiService] (bug-013), rather than reconnecting
/// and re-authenticating per call.
class _AuthedConnection {
  _AuthedConnection({required this.channel, required this.messages});

  final WebSocketChannel channel;
  final Stream<Map<String, dynamic>> messages;
}
