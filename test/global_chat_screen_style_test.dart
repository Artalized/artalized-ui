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

// REQ-UI-103 AC-001/AC-002: verifies the restyled run-notes panel actually
// paints with ColorScheme-role colours and token-based spacing, modelled on
// `_ReplyBlock` in `node_thread_view.dart`, rather than recomputed literals.

import 'dart:async';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Minimal fake covering only the surface `GlobalChatController` touches,
// mirroring `test/composed_contrast_widget_test.dart`'s own
// `_FakeMonitorService`.
class _FakeMonitorService implements PipelineMonitorApiService {
  _FakeMonitorService({this.postChatMessageImpl});

  final Future<({int id, String createdAt})> Function(String, String)?
      postChatMessageImpl;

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
  Future<List<ChatMessage>> getGlobalThread(String runId,
      {int cursor = 0}) async => [
        ChatMessage(
          id: 1,
          runId: runId,
          authorUserId: 'user-me',
          authorDisplayName: 'Me',
          body: 'Own note body.',
          createdAt: '2026-04-27T00:01:00Z',
        ),
        ChatMessage(
          id: 2,
          runId: runId,
          authorUserId: 'user-other',
          authorDisplayName: 'Other',
          body: 'Other note body.',
          createdAt: '2026-04-27T00:02:00Z',
        ),
      ];
  @override
  Future<({int id, String createdAt})> postChatMessage(
          String runId, String body) =>
      postChatMessageImpl?.call(runId, body) ??
      Future.value((id: 3, createdAt: '2026-04-27T00:03:00Z'));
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
          String runId, String nodeId) =>
      throw UnimplementedError();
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
/// the widget found at [finder].
Color _renderedTextColor(WidgetTester tester, Finder finder, [int index = 0]) {
  final richTextFinder =
      find.descendant(of: finder, matching: find.byType(RichText));
  final richText = tester.widget<RichText>(richTextFinder.at(index));
  return (richText.text as TextSpan).style!.color!;
}

void main() {
  for (final theme in [
    (name: 'light', brightness: Brightness.light),
    (name: 'dark', brightness: Brightness.dark),
  ]) {
    group('${theme.name} theme: GlobalChatScreen house style', () {
      testWidgets('own/other bubbles use ColorScheme roles and tokens',
          (tester) async {
        final builtTheme = buildAppTheme(brightness: theme.brightness);
        final service = _FakeMonitorService();
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: builtTheme,
            home: GlobalChatScreen(
              runId: 'run-1',
              monitorService: service,
              currentUserId: 'user-me',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final ownBubbleFinder = find.byKey(GlobalChatScreen.bubbleKey(1));
        final otherBubbleFinder = find.byKey(GlobalChatScreen.bubbleKey(2));

        final colorScheme = builtTheme.colorScheme;

        final ownContainer = tester.widget<Container>(ownBubbleFinder);
        final ownDecoration = ownContainer.decoration! as BoxDecoration;
        expect(ownDecoration.color, colorScheme.primaryContainer);
        expect(ownDecoration.borderRadius, AppRadius.cardRadius);
        expect(
          ownContainer.padding,
          const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
        );

        final otherContainer = tester.widget<Container>(otherBubbleFinder);
        final otherDecoration = otherContainer.decoration! as BoxDecoration;
        expect(otherDecoration.color, colorScheme.surfaceContainerHigh);
        expect(otherDecoration.borderRadius, AppRadius.cardRadius);

        // Own bubble aligned right of the other bubble.
        final ownTopRight =
            tester.getTopRight(ownBubbleFinder).dx;
        final otherTopRight =
            tester.getTopRight(otherBubbleFinder).dx;
        expect(ownTopRight, greaterThan(otherTopRight));

        // Own bubble: author, timestamp, body all onPrimaryContainer.
        expect(
          _renderedTextColor(tester, ownBubbleFinder, 0),
          colorScheme.onPrimaryContainer,
        );
        expect(
          _renderedTextColor(tester, ownBubbleFinder, 1),
          colorScheme.onPrimaryContainer,
        );
        expect(
          _renderedTextColor(tester, ownBubbleFinder, 2),
          colorScheme.onPrimaryContainer,
        );

        // Other bubble: body onSurface, timestamp onSurfaceVariant.
        expect(
          _renderedTextColor(tester, otherBubbleFinder, 1),
          colorScheme.onSurfaceVariant,
        );
        expect(
          _renderedTextColor(tester, otherBubbleFinder, 2),
          colorScheme.onSurface,
        );

        // Input field is theme-driven: no explicit border/contentPadding.
        final textField = tester.widget<TextField>(
          find.byKey(GlobalChatScreen.inputKey),
        );
        expect(textField.decoration!.border, isNull);
        expect(textField.decoration!.contentPadding, isNull);

        // Send button icon at 20px.
        final sendIcon = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(GlobalChatScreen.sendKey),
            matching: find.byType(Icon),
          ),
        );
        expect(sendIcon.size, 20);

        // AppBar title.
        expect(find.text('Threads'), findsOneWidget);
      });

      testWidgets('optimistic send shows the pending icon at 16px',
          (tester) async {
        final builtTheme = buildAppTheme(brightness: theme.brightness);
        final pendingCompleter =
            Completer<({int id, String createdAt})>();
        final service = _FakeMonitorService(
          postChatMessageImpl: (runId, body) => pendingCompleter.future,
        );
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: builtTheme,
            home: GlobalChatScreen(
              runId: 'run-1',
              monitorService: service,
              currentUserId: 'user-me',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(GlobalChatScreen.inputKey),
          'A new note',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        expect(find.byKey(GlobalChatScreen.pendingIconKey), findsOneWidget);
        final pendingIcon = tester.widget<Icon>(
          find.byKey(GlobalChatScreen.pendingIconKey),
        );
        expect(pendingIcon.size, 16);
      });

      testWidgets('post error banner uses errorContainer role',
          (tester) async {
        final builtTheme = buildAppTheme(brightness: theme.brightness);
        final service = _FakeMonitorService(
          postChatMessageImpl: (runId, body) =>
              Future<({int id, String createdAt})>.error('boom'),
        );
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: builtTheme,
            home: GlobalChatScreen(
              runId: 'run-1',
              monitorService: service,
              currentUserId: 'user-me',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(GlobalChatScreen.inputKey),
          'A failing note',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        final banner = tester.widget<MaterialBanner>(
          find.byKey(GlobalChatScreen.postErrorKey),
        );
        expect(banner.backgroundColor, builtTheme.colorScheme.errorContainer);
      });
    });
  }

  test('source scan: no literal colours, spacing or SizedBox dimensions', () {
    final source = File('lib/src/screens/global_chat_screen.dart')
        .readAsStringSync();

    expect(source.contains('withValues(alpha'), isFalse);
    expect(source.contains('withOpacity'), isFalse);
    expect(
      RegExp(r'EdgeInsets\.[a-zA-Z]+\([^)]*\b\d+(\.\d+)?\b').hasMatch(source),
      isFalse,
    );
    expect(
      RegExp(r'SizedBox\((width|height): \d').hasMatch(source),
      isFalse,
    );
  });
}
