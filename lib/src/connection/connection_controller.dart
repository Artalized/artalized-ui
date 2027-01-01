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

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../auth/auth_controller.dart';
import '../config/server_config.dart';
import 'connection_status.dart';

class ConnectionController extends ChangeNotifier {
  ConnectionController({
    required ServerConfig serverConfig,
    required AuthController authController,
    http.Client? httpClient,
    Duration pollInterval = const Duration(seconds: 5),
    Duration requestTimeout = const Duration(seconds: 2),
    this.onCheckFailed,
  }) : _serverConfig = serverConfig,
       _authController = authController,
       _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _pollInterval = pollInterval,
       _requestTimeout = requestTimeout {
    _serverConfig.addListener(_onServerUrlChanged);
    _authController.addListener(_onAuthChanged);
    if (_authController.isAuthenticated) {
      _performInitialCheck();
    }
  }

  /// Called after every health check that ends [ConnectionStatus.disconnected]
  /// or [ConnectionStatus.unreachable] (REQ-UI-108 AC-011: a reconnect
  /// attempt rediscovers the local server).
  final VoidCallback? onCheckFailed;

  final ServerConfig _serverConfig;
  final AuthController _authController;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final Duration _pollInterval;
  final Duration _requestTimeout;

  Timer? _timer;
  int _checkSeq = 0;
  ConnectionStatus _status = ConnectionStatus.disconnected;
  bool _hasConnectedOnce = false;
  String? _unreachableUrl;

  ConnectionStatus get status => _status;
  bool get isConnected => _status == ConnectionStatus.connected;

  /// The URL that failed the initial reachability check, or null when the
  /// controller has never entered the [ConnectionStatus.unreachable] state.
  String? get unreachableUrl => _unreachableUrl;

  Future<void> checkNow() async {
    if (!_authController.isAuthenticated) {
      return;
    }
    return _checkOnce();
  }

  void _onServerUrlChanged() {
    if (_authController.isAuthenticated) {
      _restartPolling();
    }
  }

  void _onAuthChanged() {
    if (_authController.isAuthenticated) {
      if (!_hasConnectedOnce) {
        _performInitialCheck();
      } else {
        _restartPolling();
      }
    } else {
      _stopPolling();
      _setStatus(ConnectionStatus.disconnected);
    }
  }

  /// One-shot launch check. On success, starts the normal polling loop.
  /// On failure, sets [ConnectionStatus.unreachable] and does not start polling.
  /// Polling only begins after this succeeds, or after a URL change triggers
  /// [_restartPolling].
  Future<void> _performInitialCheck() async {
    _stopPolling();
    _setStatus(ConnectionStatus.connecting);
    final seq = ++_checkSeq;
    final url = _serverConfig.url;
    final statusCode = await _hitHealth();
    if (seq != _checkSeq) {
      return;
    }
    if (statusCode == 200) {
      _hasConnectedOnce = true;
      _unreachableUrl = null;
      _setStatus(ConnectionStatus.connected);
      _timer = Timer.periodic(_pollInterval, (_) => _checkOnce());
    } else {
      _unreachableUrl = url;
      _setStatus(ConnectionStatus.unreachable);
      onCheckFailed?.call();
    }
  }

  void _restartPolling() {
    _stopPolling();
    _setStatus(ConnectionStatus.connecting);
    _checkOnce();
    _timer = Timer.periodic(_pollInterval, (_) => _checkOnce());
  }

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _checkOnce() async {
    final seq = ++_checkSeq;
    final statusCode = await _hitHealth();
    if (seq != _checkSeq) {
      return;
    }
    if (statusCode == 200) {
      _hasConnectedOnce = true;
      _unreachableUrl = null;
      _setStatus(ConnectionStatus.connected);
    } else {
      _setStatus(ConnectionStatus.disconnected);
      onCheckFailed?.call();
    }
  }

  Future<int?> _hitHealth() async {
    final uri = _serverConfig.uri.resolve('/health');
    // No Authorization header: /health is unauthenticated, and a browser sends
    // a CORS preflight only for a request that carries one (REQ-BUG-022).
    try {
      final response = await _httpClient.get(uri).timeout(_requestTimeout);
      return response.statusCode;
    } catch (_) {
      return null;
    }
  }

  void _setStatus(ConnectionStatus next) {
    if (_status == next) {
      return;
    }
    _status = next;
    // Guard against in-flight async callbacks completing after dispose().
    if (hasListeners) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _stopPolling();
    _serverConfig.removeListener(_onServerUrlChanged);
    _authController.removeListener(_onAuthChanged);
    if (_ownsHttpClient) {
      _httpClient.close();
    }
    super.dispose();
  }
}
