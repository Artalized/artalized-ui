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

// Bootstrap helpers for integration tests that drive a REAL running Artalized
// server (tools/platform_server.py start, which runs the installed published
// platform package, or the platform checkout's `demo/launch.sh --no-auth
// --no-flutter` for the full mock-profile demo workspace). These resolve the registered demo project and development pipeline
// over the same WebSocket protocol the UI uses, so scenario tests can bind to
// the live registration without hard-coded ids.
//
// Every entry point degrades gracefully when no server is reachable so the suite
// stays green in environments without a running server — the established
// integration-test convention (see helpers/server_check.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:web_socket_channel/web_socket_channel.dart';

const String defaultServerHttpUrl = 'http://127.0.0.1:8765';

/// Resolves the live server's HTTP base URL.
///
/// A server started on another port records it in `.artalized/dev.json` at the
/// client root (tools/platform_server.py writes it), so the port is not always
/// the canonical 8765. This reads that port when present and falls back to
/// [defaultServerHttpUrl] otherwise — mirroring how the platform's
/// `demo/run_tests.py` resolves the server config.
String resolveServerHttpUrl() {
  for (final candidate in <String>[
    '.artalized/dev.json',
  ]) {
    try {
      final file = File(candidate);
      if (!file.existsSync()) continue;
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final port = data['port'];
      if (port is int) return 'http://127.0.0.1:$port';
      if (port is String && int.tryParse(port) != null) {
        return 'http://127.0.0.1:$port';
      }
    } catch (_) {
      // Fall through to the next candidate / default.
    }
  }
  return defaultServerHttpUrl;
}

/// The registered demo development pipeline, resolved against the live server.
class LiveDevelopmentPipeline {
  const LiveDevelopmentPipeline({
    required this.projectId,
    required this.projectName,
    required this.pipelineId,
    required this.pipelineName,
    required this.workspacePath,
    required this.pipelineConfig,
  });

  final String projectId;

  /// The registered project's display name, as the projects screen renders it.
  /// A full-stack UI test needs it to pick the right project tile by what the
  /// user sees rather than by tile ordering.
  final String projectName;

  final String pipelineId;

  /// The registered pipeline's display name, as the overview screen renders it.
  final String pipelineName;

  final String workspacePath;
  final String pipelineConfig;
}

String wsUrlFromHttp(String httpUrl) {
  if (httpUrl.startsWith('https://')) return 'wss://${httpUrl.substring(8)}';
  if (httpUrl.startsWith('http://')) return 'ws://${httpUrl.substring(7)}';
  return httpUrl;
}

/// Fetches the pending HITL draft JSON for [node] in [runId], or `null` when no
/// draft has been published (e.g. an interactive text-HITL with no upstream
/// draft). Used by the AC-007 draft-panel live-run test. Returns `null` on any
/// connection/protocol error so the caller skips gracefully.
Future<Map<String, dynamic>?> fetchNodeDraft({
  required String runId,
  required String node,
  required String projectId,
  String serverHttpUrl = defaultServerHttpUrl,
  String token = '',
}) async {
  WebSocketChannel? channel;
  try {
    channel = WebSocketChannel.connect(Uri.parse(wsUrlFromHttp(serverHttpUrl)));
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();

    channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    final auth = await messages
        .firstWhere((m) => m['type'] == 'auth_ok' || m['type'] == 'auth_error')
        .timeout(const Duration(seconds: 5));
    if (auth['type'] != 'auth_ok') return null;

    channel.sink.add(jsonEncode({
      'type': 'runs.get',
      'run_id': runId,
      'project_id': projectId,
    }));
    final runResp = await messages
        .firstWhere((m) => m['type'] == 'run' || m['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (runResp['type'] == 'error') return null;
    final run = runResp['run'] as Map<String, dynamic>;
    final nodeRuns = run['node_runs'] as List<dynamic>? ?? [];
    final nodeRun = nodeRuns
        .whereType<Map<String, dynamic>>()
        .where((nr) => nr['node_id'] == node || nr['short_id'] == node)
        .firstOrNull;
    if (nodeRun == null) return null;

    channel.sink.add(jsonEncode({
      // bug-004: the server has no `hitl.get_draft` handler; the verb it
      // actually answers is `node_run.draft.get` (server/artalized_server/
      // api.py:1004), replying with a `node_run.draft` frame. Sending the
      // unhandled verb used to make this helper always fall through to the
      // catch-all `null` return below.
      'type': 'node_run.draft.get',
      'run_id': runId,
      'node_run_id': nodeRun['id'],
    }));
    final draftResp = await messages
        .firstWhere((m) => m['type'] == 'node_run.draft' || m['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (draftResp['type'] == 'error') return null;
    return draftResp['draft'] as Map<String, dynamic>?;
  } catch (_) {
    return null;
  } finally {
    await channel?.sink.close();
  }
}

/// Resolves the registered development pipeline from a no-auth live server.
///
/// Returns `null` when the server is unreachable or the development pipeline is
/// not registered — the caller skips the test in that case.
Future<LiveDevelopmentPipeline?> resolveDevelopmentPipeline({
  String serverHttpUrl = defaultServerHttpUrl,
  String token = '',
  String pipelineConfig = '.artalized/pipelines/development.yaml',
}) async {
  WebSocketChannel? channel;
  try {
    channel = WebSocketChannel.connect(Uri.parse(wsUrlFromHttp(serverHttpUrl)));
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();

    channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    final auth = await messages
        .firstWhere((m) => m['type'] == 'auth_ok' || m['type'] == 'auth_error')
        .timeout(const Duration(seconds: 5));
    if (auth['type'] != 'auth_ok') return null;

    channel.sink.add(jsonEncode({'type': 'list_projects'}));
    final projectsResp = await messages
        .firstWhere((m) => m['type'] == 'projects_list' || m['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (projectsResp['type'] == 'error') return null;
    final projects = projectsResp['projects'] as List<dynamic>? ?? [];
    if (projects.isEmpty) return null;

    for (final p in projects.whereType<Map<String, dynamic>>()) {
      final projectId = p['id'] as String;
      channel.sink.add(jsonEncode({
        'type': 'list_pipelines',
        'project_id': projectId,
      }));
      final pipelinesResp = await messages
          .firstWhere((m) => m['type'] == 'pipelines_list' || m['type'] == 'error')
          .timeout(const Duration(seconds: 10));
      if (pipelinesResp['type'] == 'error') continue;
      final pipelines = pipelinesResp['pipelines'] as List<dynamic>? ?? [];
      final match = pipelines
          .whereType<Map<String, dynamic>>()
          .where((pl) => pl['pipeline_config'] == pipelineConfig)
          .firstOrNull;
      if (match != null) {
        return LiveDevelopmentPipeline(
          projectId: projectId,
          projectName: p['name'] as String? ?? '',
          pipelineId: match['id'] as String,
          pipelineName: match['name'] as String? ?? '',
          workspacePath: match['workspace_path'] as String,
          pipelineConfig: match['pipeline_config'] as String,
        );
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    await channel?.sink.close();
  }
}

/// The run ids currently recorded for [pipelineId], newest first, as the server
/// run store reports them over `runs.list`.
///
/// Returns an empty list on any connection/protocol error so a caller can treat
/// "no runs observable" and "server gone" alike and skip rather than hang.
Future<List<String>> fetchRunIds({
  required String projectId,
  required String pipelineId,
  String serverHttpUrl = defaultServerHttpUrl,
  String token = '',
}) async {
  final runs = await _fetchRuns(
    projectId: projectId,
    pipelineId: pipelineId,
    serverHttpUrl: serverHttpUrl,
    token: token,
  );
  return runs.map((r) => r['id'] as String).toList(growable: false);
}

/// The server run store's status for [runId] (`running`, `paused`, `completed`,
/// `failed`, ...), or null when the run is unknown or the server is unreachable.
///
/// This is the API-side half of the AC-004 cross-check: the same run the UI
/// monitor renders, read straight from the server rather than from the app.
Future<String?> fetchRunStatus({
  required String runId,
  required String projectId,
  required String pipelineId,
  String serverHttpUrl = defaultServerHttpUrl,
  String token = '',
}) async {
  final runs = await _fetchRuns(
    projectId: projectId,
    pipelineId: pipelineId,
    serverHttpUrl: serverHttpUrl,
    token: token,
  );
  for (final run in runs) {
    if (run['id'] == runId) return run['status'] as String?;
  }
  return null;
}

Future<List<Map<String, dynamic>>> _fetchRuns({
  required String projectId,
  required String pipelineId,
  required String serverHttpUrl,
  required String token,
}) async {
  WebSocketChannel? channel;
  try {
    channel = WebSocketChannel.connect(Uri.parse(wsUrlFromHttp(serverHttpUrl)));
    final messages = channel.stream
        .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
        .asBroadcastStream();

    channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));
    final auth = await messages
        .firstWhere((m) => m['type'] == 'auth_ok' || m['type'] == 'auth_error')
        .timeout(const Duration(seconds: 5));
    if (auth['type'] != 'auth_ok') return const [];

    channel.sink.add(jsonEncode({
      'type': 'runs.list',
      'project_id': projectId,
      'pipeline_id': pipelineId,
    }));
    final resp = await messages
        .firstWhere((m) => m['type'] == 'runs_list' || m['type'] == 'error')
        .timeout(const Duration(seconds: 10));
    if (resp['type'] == 'error') return const [];
    final runs = resp['runs'] as List<dynamic>? ?? const [];
    return runs.whereType<Map<String, dynamic>>().toList(growable: false);
  } catch (_) {
    return const [];
  } finally {
    await channel?.sink.close();
  }
}
