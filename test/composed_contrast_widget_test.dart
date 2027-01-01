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

// REQ-UI-095 AC-002: measures the three composed presentation surfaces the
// client-UX audit flagged -- the command palette's selected row, the
// connection status banner, and the node-thread 'You' reply bubble -- as
// they actually render, not as recomputed token pairs. `theme_contrast_test`
// gates bare token pairs; this file gates what a widget actually paints on
// top of a themed `ColorScheme` container. REQ-UI-103 AC-3 extends the gate
// with the restyled run-notes panel's own and other-author message bubbles.

import 'dart:async';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

// Minimal fake covering only the surface `NodeThreadController` touches for a
// single already-resolved HITL turn, mirroring
// `test/node_thread_controller_test.dart`'s own `_FakeThreadService` and
// `test/run_threads_pane_test.dart`'s own `_FakeMonitorService`.
class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService(this.history, {this.globalThreadMessages = const []});

  final NodeThreadHistory history;
  final List<ChatMessage> globalThreadMessages;

  final _chatPosted = StreamController<ChatMessagePosted>.broadcast();
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();
  final _runStateChanges = StreamController<RunStatusChange>.broadcast();

  @override
  Stream<ChatMessagePosted> get chatMessagePosted => _chatPosted.stream;
  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;
  @override
  Stream<RunStatusChange> get runStateChanges => _runStateChanges.stream;

  @override
  Future<List<ChatThread>> listChatThreads(String runId) async => const [];
  @override
  Future<void> markChatRead(
          String runId, String threadKey, int lastSeenMessageId) async {}
  @override
  Future<List<ChatMessage>> getGlobalThread(String runId, {int cursor = 0}) async =>
      globalThreadMessages;
  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      throw UnimplementedError();
  @override
  Future<void> initialize(String projectId, String pipelineId) async {}
  @override
  Future<List<PipelineRun>> listRuns() async => const [];
  @override
  Future<DagSnapshot> getDag(String runId) => throw UnimplementedError();
  @override
  Future<Map<String, NodeOutput>> getNodeOutputs(String runId) =>
      throw UnimplementedError();
  @override
  Future<void> triggerRun() => throw UnimplementedError();
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      history;
  @override
  Future<void> respondToHitlMessage(
    String runId,
    String nodeRunId,
    String response, {
    int turnIndex = 0,
  }) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlAccept(String runId, String nodeRunId,
          {int turnIndex = 0}) =>
      throw UnimplementedError();
  @override
  Future<void> respondToHitlReviewDecide(
    String runId,
    String nodeRunId, {
    required String decision,
    String? feedback,
    Object? editedOutput,
  }) =>
      throw UnimplementedError();
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}
  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  void dispose() {
    _chatPosted.close();
    _stateChanges.close();
    _outputChunks.close();
    _hitlPending.close();
    _hitlPromptChunks.close();
    _draftUpdates.close();
    _runStateChanges.close();
  }
}

/// Reads the resolved text colour of the [index]th `RichText` descendant of
/// the widget found at [finder] -- what `DefaultTextStyle`/an explicit
/// `TextStyle` actually resolves to on screen, not a recomputed token.
Color _renderedTextColor(WidgetTester tester, Finder finder, [int index = 0]) {
  final richTextFinder = find.descendant(of: finder, matching: find.byType(RichText));
  final richText = tester.widget<RichText>(richTextFinder.at(index));
  return (richText.text as TextSpan).style!.color!;
}

void main() {
  for (final theme in [
    (name: 'dark', brightness: Brightness.dark),
    (name: 'light', brightness: Brightness.light),
  ]) {
    group('${theme.name} theme: composed-surface contrast (AC-002)', () {
      testWidgets('command palette selected row clears 4.5:1', (tester) async {
        final entries = [
          PaletteEntry(
            id: 'entry-1',
            title: 'Open pipeline',
            subtitle: 'artalized/reference',
            category: 'Pipelines',
            icon: Icons.play_arrow,
            execute: () {},
          ),
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: theme.brightness),
            home: CommandPalette(entries: entries),
          ),
        );
        await tester.pump();

        // The dialog opens with the first row selected by default.
        final rowFinder = find.byKey(CommandPalette.rowKey('entry-1'));
        final material = tester.widget<Material>(
          find.ancestor(of: rowFinder, matching: find.byType(Material)).first,
        );
        final background = material.color!;

        final titleColor = _renderedTextColor(tester, rowFinder, 0);
        final trailingColor = _renderedTextColor(tester, rowFinder, 2);

        expect(
          contrastRatio(titleColor, background),
          greaterThanOrEqualTo(4.5),
          reason: 'selected row title must clear WCAG AA against its '
              'container background in the ${theme.name} theme',
        );
        expect(
          contrastRatio(trailingColor, background),
          greaterThanOrEqualTo(4.5),
          reason: 'selected row trailing category label must clear WCAG AA '
              'against its container background in the ${theme.name} theme',
        );
      });

      testWidgets(
          'connection status banner clears 4.5:1 for connecting, '
          'disconnected and unreachable', (tester) async {
        final builtTheme = buildAppTheme(brightness: theme.brightness);
        final authController = AuthController(_FakeBannerAuthClient());
        await authController.login();
        final serverConfig = ServerConfig(initialUrl: 'http://localhost:1');
        ConnectionController? previousController;

        Future<void> pumpStatus(http.Client client) async {
          previousController?.dispose();
          final controller = ConnectionController(
            serverConfig: serverConfig,
            authController: authController,
            httpClient: client,
            requestTimeout: const Duration(milliseconds: 50),
            pollInterval: const Duration(milliseconds: 50),
          );
          previousController = controller;
          await tester.pumpWidget(
            MaterialApp(
              theme: builtTheme,
              home: ChangeNotifierProvider<ConnectionController>.value(
                value: controller,
                child: const Scaffold(body: ConnectionStatusBanner()),
              ),
            ),
          );
        }

        // `connecting`: the controller sets this status synchronously in its
        // constructor, before the (deliberately slow) health check resolves,
        // so a single frame renders it without needing to advance the fake
        // clock into the health check's own response.
        await pumpStatus(_SlowMockClient());
        await tester.pump();
        _expectBannerClears(tester, theme.name, 'connecting');

        // `unreachable`: the health check resolves immediately with a
        // non-2xx status.
        await pumpStatus(_FixedStatusMockClient(500));
        await tester.pump();
        _expectBannerClears(tester, theme.name, 'unreachable');

        // `disconnected`: only reachable after a prior successful check --
        // the first poll succeeds, the next one (after `pollInterval`) fails.
        var callCount = 0;
        await pumpStatus(
          _CallbackMockClient(() => callCount++ == 0 ? 200 : 500),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        _expectBannerClears(tester, theme.name, 'disconnected');

        previousController?.dispose();
      });

      test('connected banner pair clears 4.5:1 (unreachable via build -- '
          'measured through the extracted helper)', () {
        final builtTheme = buildAppTheme(brightness: theme.brightness);
        final colours = ConnectionStatusBanner.coloursFor(
          ConnectionStatus.connected,
          builtTheme,
        );
        expect(
          contrastRatio(colours.foreground, colours.background),
          greaterThanOrEqualTo(4.5),
          reason: 'connected banner pair must clear WCAG AA in the '
              '${theme.name} theme',
        );
      });

      testWidgets("node thread 'You' reply bubble clears 4.5:1",
          (tester) async {
        final service = _FakeMonitorService(
          const NodeThreadHistory(
            nodeRunId: 'nr-1',
            turns: [
              NodeThreadTurn(
                turnIndex: 0,
                prompt: 'Proceed?',
                response: 'Yes, go ahead.',
              ),
            ],
          ),
        );
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: theme.brightness),
            home: Scaffold(
              body: NodeThreadView(
                runId: 'run-1',
                nodeId: 'chat',
                monitorService: service,
                initialStatus: NodeRunStatus.succeeded,
                manageSubscription: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final replyFinder = find.byKey(NodeThreadView.replyBlockKey);
        final container = tester.widget<Container>(replyFinder);
        final background = (container.decoration! as BoxDecoration).color!;

        final labelColor = _renderedTextColor(tester, replyFinder, 0);
        final bodyColor = _renderedTextColor(tester, replyFinder, 1);

        expect(
          contrastRatio(labelColor, background),
          greaterThanOrEqualTo(4.5),
          reason: "'You' label must clear WCAG AA against the reply bubble "
              'in the ${theme.name} theme',
        );
        expect(
          contrastRatio(bodyColor, background),
          greaterThanOrEqualTo(4.5),
          reason: 'reply body text must clear WCAG AA against the reply '
              'bubble in the ${theme.name} theme',
        );
      });

      testWidgets(
          'run-notes own and other bubbles clear 4.5:1 (REQ-UI-103 AC-3)',
          (tester) async {
        final service = _FakeMonitorService(
          const NodeThreadHistory(nodeRunId: 'nr-1', turns: []),
          globalThreadMessages: const [
            ChatMessage(
              id: 1,
              runId: 'run-1',
              authorUserId: 'user-me',
              authorDisplayName: 'Me',
              body: 'Own note body.',
              createdAt: '2026-04-27T00:01:00Z',
            ),
            ChatMessage(
              id: 2,
              runId: 'run-1',
              authorUserId: 'user-other',
              authorDisplayName: 'Other',
              body: 'Other note body.',
              createdAt: '2026-04-27T00:02:00Z',
            ),
          ],
        );
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness: theme.brightness),
            home: GlobalChatScreen(
              runId: 'run-1',
              monitorService: service,
              currentUserId: 'user-me',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final ownFinder = find.byKey(GlobalChatScreen.bubbleKey(1));
        final otherFinder = find.byKey(GlobalChatScreen.bubbleKey(2));

        final ownBackground =
            (tester.widget<Container>(ownFinder).decoration! as BoxDecoration)
                .color!;
        final otherBackground = (tester.widget<Container>(otherFinder).decoration!
                as BoxDecoration)
            .color!;

        // Own bubble: author (0), timestamp (1), body (2).
        for (var i = 0; i < 3; i++) {
          final color = _renderedTextColor(tester, ownFinder, i);
          expect(
            contrastRatio(color, ownBackground),
            greaterThanOrEqualTo(4.5),
            reason: 'own run-notes bubble text index $i must clear WCAG AA '
                'in the ${theme.name} theme',
          );
        }

        // Other bubble: author (0), timestamp (1), body (2).
        for (var i = 0; i < 3; i++) {
          final color = _renderedTextColor(tester, otherFinder, i);
          expect(
            contrastRatio(color, otherBackground),
            greaterThanOrEqualTo(4.5),
            reason: 'other run-notes bubble text index $i must clear WCAG AA '
                'in the ${theme.name} theme',
          );
        }
      });
    });
  }
}

void _expectBannerClears(WidgetTester tester, String themeName, String label) {
  final container = tester.widget<Container>(find.byKey(ConnectionStatusBanner.bannerKey));
  final background = container.color!;
  final textColor = _renderedTextColor(
    tester,
    find.byKey(ConnectionStatusBanner.statusTextKey),
  );
  expect(
    contrastRatio(textColor, background),
    greaterThanOrEqualTo(4.5),
    reason: '$label banner text must clear WCAG AA in the $themeName theme',
  );
}

class _FakeBannerAuthClient implements AuthClient {
  @override
  Future<AuthResult> login() async =>
      const AuthResult(token: 'fake-token', userId: 'test-user');

  @override
  Future<void> logout() async {}
}

/// Never resolves within a single, non-time-advancing `tester.pump()` --
/// used to hold [ConnectionController] in its `connecting` state for one
/// frame without waiting out a real (or simulated) delay.
class _SlowMockClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

class _FixedStatusMockClient extends http.BaseClient {
  _FixedStatusMockClient(this.statusCode);

  final int statusCode;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(const Stream.empty(), statusCode);
  }
}

class _CallbackMockClient extends http.BaseClient {
  _CallbackMockClient(this.statusCodeForCall);

  final int Function() statusCodeForCall;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(const Stream.empty(), statusCodeForCall());
  }
}
