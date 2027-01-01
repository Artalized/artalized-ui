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
import 'dart:io';

class MockRequest {
  MockRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
  });

  final String method;
  final String path;
  final Map<String, List<String>> headers;
  final String body;

  String? header(String name) {
    final values = headers[name.toLowerCase()];
    if (values == null || values.isEmpty) {
      return null;
    }
    return values.first;
  }
}

class MockResponse {
  const MockResponse({
    this.statusCode = 200,
    this.body = '',
    this.headers = const {'content-type': 'application/json'},
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
}

typedef MockHandler = FutureOr<MockResponse> Function(MockRequest request);

// Wraps a dart:io WebSocket with a StreamIterator so the handler can call
// receiveJson() sequentially without cancelling the underlying stream.
class MockWebSocketSession {
  MockWebSocketSession(WebSocket ws)
      : _ws = ws,
        _iter = StreamIterator<dynamic>(ws);

  final WebSocket _ws;
  final StreamIterator<dynamic> _iter;

  void sendJson(Map<String, dynamic> msg) => _ws.add(jsonEncode(msg));

  Future<Map<String, dynamic>> receiveJson() async {
    final hasNext = await _iter.moveNext();
    if (!hasNext) {
      throw StateError('WebSocket closed before next message');
    }
    return jsonDecode(_iter.current as String) as Map<String, dynamic>;
  }

  Future<void> get done => _ws.done;

  Future<void> close() async {
    await _iter.cancel();
    await _ws.close();
  }
}

// WebSocket handler receives a [MockWebSocketSession] for sequential
// send/receive without stream cancellation side-effects.
typedef MockWsHandler = Future<void> Function(MockWebSocketSession session);

class MockServer {
  MockServer._(this._server);

  final HttpServer _server;
  final List<MockRequest> _requests = [];
  final Map<String, MockHandler> _handlers = {};
  MockHandler? _defaultHandler;
  final Map<String, MockWsHandler> _wsHandlers = {};

  static Future<MockServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final mock = MockServer._(server);
    unawaited(mock._listen());
    return mock;
  }

  String get url => 'http://${_server.address.host}:${_server.port}';

  List<MockRequest> get requests => List.unmodifiable(_requests);

  List<MockRequest> requestsFor(String path) =>
      _requests.where((r) => r.path == path).toList(growable: false);

  void clearRequests() => _requests.clear();

  void respondTo(String path, MockHandler handler) {
    _handlers[path] = handler;
  }

  void respondToDefault(MockHandler handler) {
    _defaultHandler = handler;
  }

  // Register a WebSocket handler for the given path. The [handler] receives a
  // [MockWebSocketSession] and must handle the full conversation.
  void respondToWebSocket(String path, MockWsHandler handler) {
    _wsHandlers[path] = handler;
  }

  Future<void> stop() async {
    await _server.close(force: true);
  }

  Future<void> _listen() async {
    await for (final request in _server) {
      try {
        await _handle(request);
      } catch (error, stack) {
        stderr.writeln('MockServer error: $error\n$stack');
        if (!request.response.headers.persistentConnection) {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        }
      }
    }
  }

  Future<void> _handle(HttpRequest request) async {
    // Handle WebSocket upgrade requests before reading the body.
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final wsHandler = _wsHandlers[request.uri.path];
      if (wsHandler != null) {
        final ws = await WebSocketTransformer.upgrade(request);
        unawaited(wsHandler(MockWebSocketSession(ws)));
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final body = await utf8.decodeStream(request);
    final headers = <String, List<String>>{};
    request.headers.forEach(
      (name, values) => headers[name.toLowerCase()] = values,
    );
    final mockRequest = MockRequest(
      method: request.method,
      path: request.uri.path,
      headers: headers,
      body: body,
    );
    _requests.add(mockRequest);

    final handler = _handlers[request.uri.path] ?? _defaultHandler;
    final MockResponse response;
    if (handler == null) {
      response = const MockResponse(statusCode: 404, body: '');
    } else {
      response = await handler(mockRequest);
    }

    request.response.statusCode = response.statusCode;
    response.headers.forEach(request.response.headers.set);
    request.response.write(response.body);
    await request.response.close();
  }
}


