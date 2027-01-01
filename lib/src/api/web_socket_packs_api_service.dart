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
import '../models/pack.dart';
import '../packs/packs_api_service.dart';

/// Talks to the pack-management verbs (`list_installed_packs`,
/// `list_available_packs`, `install_packs`, `install_third_party_pack`,
/// `remove_pack`, `packs.readiness`, `list_pack_grants`, `pack_grant_add`,
/// `pack_grant_revoke`) over a fresh, short-lived authenticated connection per call --
/// the same shape [WebSocketProjectApiService] uses, since every pack
/// operation here is a single request/response with no server-pushed state to
/// stay subscribed to.
class WebSocketPacksApiService implements PacksApiService {
  WebSocketPacksApiService({
    required ServerConfig serverConfig,
    required AuthController authController,
  })  : _serverConfig = serverConfig,
        _authController = authController;

  final ServerConfig _serverConfig;
  final AuthController _authController;

  @override
  Future<List<PackSummary>> listInstalledPacks(String workspacePath) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'list_installed_packs',
        'workspace': workspacePath,
      }));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'installed_packs_list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      _throwIfError(response);
      return (response['packs'] as List<dynamic>)
          .map((p) => PackSummary.fromJson(p as Map<String, dynamic>))
          .toList();
    });
  }

  @override
  Future<List<PackSummary>> listAvailablePacks() async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({'type': 'list_available_packs'}));
      final response = await messages
          .firstWhere(
            (msg) =>
                msg['type'] == 'available_packs_list' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      _throwIfError(response);
      return (response['packs'] as List<dynamic>)
          .map((p) => PackSummary.fromJson(p as Map<String, dynamic>))
          .toList();
    });
  }

  @override
  Future<PackInstallResult> installBundledPack(
    String projectId,
    String packName,
  ) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'install_packs',
        'project_id': projectId,
        'packs': [packName],
      }));
      return _awaitInstallResult(messages);
    });
  }

  @override
  Future<PackInstallResult> installArtifactPack(
    String projectId, {
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  }) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'install_third_party_pack',
        'project_id': projectId,
        'name': name,
        'origin': origin,
        'sha256': sha256,
        ..._signatureFields(publisherId, signature),
      }));
      return _awaitInstallResult(messages);
    });
  }

  @override
  Future<PackInstallResult> installGitPack(
    String projectId, {
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  }) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'install_third_party_pack',
        'project_id': projectId,
        'name': name,
        'git': git,
        'ref': ref,
        ..._signatureFields(publisherId, signature),
      }));
      return _awaitInstallResult(messages);
    });
  }

  /// Both-or-neither: the two fields are omitted entirely rather than sent
  /// empty, matching the server's field-attributed validation.
  Map<String, String> _signatureFields(String? publisherId, String? signature) {
    if (publisherId == null || publisherId.isEmpty) {
      return const {};
    }
    if (signature == null || signature.isEmpty) {
      return const {};
    }
    return {'publisher': publisherId, 'signature': signature};
  }

  @override
  Future<List<PipelineReadiness>> getReadiness(String projectId) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'packs.readiness',
        'project_id': projectId,
      }));
      final response = await messages
          .firstWhere(
            (msg) => msg['type'] == 'pack_readiness' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 30));
      _throwIfError(response);
      return PipelineReadiness.listFromJson(response['pipeline_readiness']);
    });
  }

  @override
  Future<void> removePack(String projectId, String packName) async {
    return _withAuth((channel, messages) async {
      channel.sink.add(jsonEncode({
        'type': 'remove_pack',
        'project_id': projectId,
        'pack': packName,
      }));
      final response = await messages
          .firstWhere(
            (msg) => msg['type'] == 'pack_removed' || msg['type'] == 'error',
          )
          .timeout(const Duration(seconds: 10));
      _throwIfError(response);
    });
  }

  @override
  Future<ClaudeLoginGrants> getClaudeLoginGrants() async {
    final response = await _grantRequest(
      {'type': 'list_pack_grants'},
      replyType: 'pack_grants',
    );
    return ClaudeLoginGrants.fromJson(response['grants']);
  }

  @override
  Future<void> allowPermission(String packName, String capability) =>
      _grantRequest({
        'type': 'pack_grant_add',
        'capability': capability,
        'pack': packName,
      }, replyType: 'pack_grant_added');

  @override
  Future<void> withdrawPermission(String packName, String capability) =>
      _grantRequest({
        'type': 'pack_grant_revoke',
        'capability': capability,
        'pack': packName,
      }, replyType: 'pack_grant_revoked');

  @override
  Future<void> allowClaudeLogin(String? packName) => _grantRequest({
    'type': 'pack_grant_add',
    'capability': ClaudeLoginGrants.capability,
    'pack': ?packName,
  }, replyType: 'pack_grant_added');

  @override
  Future<void> withdrawClaudeLogin(String? packName) => _grantRequest({
    'type': 'pack_grant_revoke',
    'capability': ClaudeLoginGrants.capability,
    'pack': ?packName,
  }, replyType: 'pack_grant_revoked');

  Future<Map<String, dynamic>> _grantRequest(
    Map<String, dynamic> request, {
    required String replyType,
  }) => _withAuth((channel, messages) async {
    channel.sink.add(jsonEncode(request));
    final response = await messages
        .firstWhere(
          (msg) => msg['type'] == replyType || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 10));
    _throwIfError(response);
    return response;
  });

  Future<PackInstallResult> _awaitInstallResult(
    Stream<Map<String, dynamic>> messages,
  ) async {
    final response = await messages
        .firstWhere(
          (msg) => msg['type'] == 'packs_installed' || msg['type'] == 'error',
        )
        .timeout(const Duration(seconds: 30));
    _throwIfError(response);
    return PackInstallResult.fromJson(response);
  }

  void _throwIfError(Map<String, dynamic> response) {
    if (response['type'] == 'error') {
      throw PackApiException(
        response['message'] as String? ?? 'Unknown error',
        field: response['field'] as String?,
      );
    }
  }

  Future<T> _withAuth<T>(
    Future<T> Function(
      WebSocketChannel channel,
      Stream<Map<String, dynamic>> messages,
    ) callback,
  ) async {
    final token = _authController.token;
    if (token == null) {
      throw PackApiException('Not authenticated');
    }

    final wsUrl = _toWebSocketUrl(_serverConfig.url);
    final channel = WebSocketChannel.connect(Uri.parse(wsUrl));

    try {
      final messages = channel.stream
          .map((raw) => jsonDecode(raw as String) as Map<String, dynamic>)
          .asBroadcastStream();

      channel.sink.add(jsonEncode({'type': 'resume', 'session_token': token}));

      final authResult = await messages
          .firstWhere(
            (msg) => msg['type'] == 'auth_ok' || msg['type'] == 'auth_error',
          )
          .timeout(const Duration(seconds: 10));
      if (authResult['type'] == 'auth_error') {
        await _authController.logout(because: SignInEnd.unknown);
        throw PackApiException(authResult['error'] as String);
      }

      return await callback(channel, messages);
    } on TimeoutException {
      throw PackApiException('Server did not respond in time');
    } finally {
      await channel.sink.close();
    }
  }

  String _toWebSocketUrl(String httpUrl) {
    if (httpUrl.startsWith('https://')) {
      return 'wss://${httpUrl.substring(8)}';
    }
    return 'ws://${httpUrl.substring(7)}';
  }
}
