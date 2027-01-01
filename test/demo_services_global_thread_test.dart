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

// REQ-UI-103 TC-004: the demo's global thread is seeded with own + other
// author messages, consistent with the `listChatThreads` preview, so the
// restyled run-notes panel is non-empty offline.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _runId = 'demo-run-1';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('getGlobalThread is seeded with own + other author messages',
      () async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    final messages = await service.getGlobalThread(_runId);

    expect(messages.length, greaterThanOrEqualTo(2));
    expect(messages.any((m) => m.authorUserId == 'demo-owner'), isTrue);
    expect(
      messages.any((m) => m.authorUserId != 'demo-owner'),
      isTrue,
    );

    // Ids strictly increase.
    for (var i = 1; i < messages.length; i++) {
      expect(messages[i].id, greaterThan(messages[i - 1].id));
    }
  });

  test('last seeded message matches the listChatThreads preview', () async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    final messages = await service.getGlobalThread(_runId);
    final threads = await service.listChatThreads(_runId);
    final preview = threads.first;

    expect(messages.last.body, preview.lastMessagePreview);
    expect(messages.last.createdAt, preview.lastActivityAt);
  });

  test('cursor filters to messages with a greater id', () async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    final all = await service.getGlobalThread(_runId);
    final afterCursor =
        await service.getGlobalThread(_runId, cursor: all[1].id);

    expect(afterCursor.length, 1);
    expect(afterCursor.single.id, all.last.id);
  });

  testWidgets(
      'GlobalChatScreen backed by the demo fake shows the seeded messages',
      (tester) async {
    final service = DemoPipelineMonitorApiService();
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(brightness: Brightness.dark),
        home: GlobalChatScreen(
          runId: _runId,
          monitorService: service,
          currentUserId: 'demo-owner',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(GlobalChatScreen.messageListKey), findsOneWidget);
    expect(find.byKey(GlobalChatScreen.emptyStateKey), findsNothing);

    final messages = await service.getGlobalThread(_runId);
    for (final message in messages) {
      expect(find.text(message.body), findsOneWidget);
    }
  });
}
