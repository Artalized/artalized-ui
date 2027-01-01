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
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// bug-012: agent output freely contains emoji, and hosts without a system
// emoji font (the default on WSL / minimal Linux installs) rendered them as
// tofu squares because the app neither bundled an emoji-capable font nor
// declared a fontFamilyFallback. The app theme now lists the bundled
// monochrome Noto Emoji font as the glyph fallback on every text style.

// Minimal fake: only the surface NodeThreadController touches. Members the
// test never exercises fall through to noSuchMethod.
class _FakeThreadService implements PipelineMonitorApiService {
  final _outputChunks = StreamController<NodeOutputChunk>.broadcast();
  final _hitlPending = StreamController<HitlPendingItem>.broadcast();
  final _hitlPromptChunks = StreamController<HitlPromptChunk>.broadcast();
  final _stateChanges = StreamController<DagNodeStateChange>.broadcast();
  final _draftUpdates = StreamController<HitlDraft>.broadcast();

  @override
  Stream<NodeOutputChunk> get outputChunks => _outputChunks.stream;
  @override
  Stream<HitlPendingItem> get hitlPending => _hitlPending.stream;
  @override
  Stream<HitlPromptChunk> get hitlPromptChunks => _hitlPromptChunks.stream;
  @override
  Stream<DagNodeStateChange> get stateChanges => _stateChanges.stream;
  @override
  Stream<HitlDraft> get draftUpdates => _draftUpdates.stream;

  void pushOutputChunk(NodeOutputChunk chunk) => _outputChunks.add(chunk);

  @override
  Future<NodeThreadHistory> fetchThreadHistory(
          String runId, String nodeId) async =>
      const NodeThreadHistory(nodeRunId: null, turns: []);

  @override
  Future<void> subscribeRun(String runId) async {}
  @override
  Future<void> unsubscribeRun(String runId) async {}
  @override
  Future<void> fetchPrompt(String runId, String nodeRunId) async {}
  @override
  Future<void> fetchDraft(String runId, String nodeRunId) async {}
  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

void main() {
  test('the app theme lists the bundled emoji font as a glyph fallback', () {
    final theme = buildAppTheme();
    for (final style in [
      theme.textTheme.bodyMedium,
      theme.textTheme.bodySmall,
      theme.textTheme.titleMedium,
      theme.primaryTextTheme.bodyMedium,
    ]) {
      expect(style, isNotNull);
      expect(style!.fontFamilyFallback, contains('Noto Emoji'));
    }
  });

  // REQ-UI-081 TC-006: `IBM Plex Sans` becoming the primary family (Task
  // 01/02) is precisely the kind of change that could drop the emoji
  // fallback -- assert every AppTypeScale style, and every non-null style
  // ThemeData.textTheme actually carries in both brightnesses, still lists
  // it. The three pre-existing tests above are left unchanged as the
  // regression baseline; this test is additive.
  test('every AppTypeScale style carries the Noto Emoji fallback', () {
    for (final style in [
      AppTypeScale.narration,
      AppTypeScale.body,
      AppTypeScale.label,
      AppTypeScale.sectionLabel,
      AppTypeScale.identifier,
    ]) {
      expect(style.fontFamilyFallback, contains('Noto Emoji'));
    }
  });

  // DEV-002 (closed by this task): a TextTheme slot left unset by
  // `_buildTextTheme`'s `base` does NOT stay null in the built `ThemeData`
  // -- Flutter merges it in from the default Material Typography (Roboto,
  // no fallback list), so this test genuinely covers all fifteen slots
  // rather than a "whichever happen to be non-null" subset. That merge
  // behavior is exactly what silently dropped the fallback on
  // `titleLarge` (Material 3 AppBar's default `titleTextStyle` --
  // `node_detail_screen.dart` renders an agent-controlled node label
  // through it) before `_buildTextTheme` started setting every slot.
  test('every style of buildAppTheme().textTheme carries the Noto Emoji '
      'fallback, in both brightnesses', () {
    for (final brightness in [Brightness.dark, Brightness.light]) {
      final textTheme = buildAppTheme(brightness: brightness).textTheme;
      final styles = <String, TextStyle?>{
        'displayLarge': textTheme.displayLarge,
        'displayMedium': textTheme.displayMedium,
        'displaySmall': textTheme.displaySmall,
        'headlineLarge': textTheme.headlineLarge,
        'headlineMedium': textTheme.headlineMedium,
        'headlineSmall': textTheme.headlineSmall,
        'titleLarge': textTheme.titleLarge,
        'titleMedium': textTheme.titleMedium,
        'titleSmall': textTheme.titleSmall,
        'bodyLarge': textTheme.bodyLarge,
        'bodyMedium': textTheme.bodyMedium,
        'bodySmall': textTheme.bodySmall,
        'labelLarge': textTheme.labelLarge,
        'labelMedium': textTheme.labelMedium,
        'labelSmall': textTheme.labelSmall,
      };
      styles.forEach((name, style) {
        expect(style, isNotNull, reason: '$brightness textTheme.$name');
        expect(
          style!.fontFamilyFallback,
          contains('Noto Emoji'),
          reason: '$brightness textTheme.$name must fall back to Noto Emoji',
        );
      });
    }
  });

  test('styles derived via copyWith keep the emoji fallback', () {
    // The transcript blocks derive their style from the theme with
    // copyWith(fontFamily: 'monospace') — the fallback list must survive.
    final theme = buildAppTheme();
    final derived =
        theme.textTheme.bodySmall!.copyWith(fontFamily: 'monospace');
    expect(derived.fontFamilyFallback, contains('Noto Emoji'));
  });

  testWidgets('an emoji-bearing transcript renders without exceptions',
      (tester) async {
    const emojiText = 'Deployed successfully \u{2705} \u{1F680} — party time '
        '\u{1F389}\u{1F44D}';
    final service = _FakeThreadService();
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: NodeThreadView(
          runId: 'run-1',
          nodeId: 'chat',
          monitorService: service,
          initialStatus: NodeRunStatus.running,
          manageSubscription: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    service.pushOutputChunk(const NodeOutputChunk(
      runId: 'run-1',
      nodeId: 'chat',
      content: emojiText,
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('\u{1F680}'), findsOneWidget);
  });
}
