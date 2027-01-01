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

// REQ-UI-109: skill editor screen (source, live preview, tabs, dirty/close,
// conflict, read-only) driven through its rendered affordances.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _workspace = '/ws';

const _markdown = '''
# Title

- item one

```python
print("hi")
```

| key | value |
| --- | ----- |
| alpha | beta |

[docs](https://example.com)
''';

class _FakeSkillService extends DemoSkillApiService {
  _FakeSkillService(this.initial);

  final String initial;
  final List<String?> writtenHashes = [];
  final List<SkillBinding?> readBindings = [];
  final List<SkillBinding?> writeBindings = [];
  String? disk;

  @override
  Future<SkillDocument> readSkill(
    String workspace,
    String skillRef, {
    SkillBinding? binding,
  }) async {
    readBindings.add(binding);
    if (skillRef.startsWith('reference:')) {
      return super.readSkill(workspace, skillRef, binding: binding);
    }
    final content = disk ?? initial;
    return SkillDocument(
      skillRef: skillRef,
      content: content,
      contentHash: DemoSkillApiService.hashOf(content),
      path: '.artalized/nodes/$skillRef/context.md',
    );
  }

  @override
  Future<SkillSaveResult> writeSkill(
    String workspace,
    String skillRef,
    String content, {
    String? expectedHash,
    SkillBinding? binding,
  }) async {
    writtenHashes.add(expectedHash);
    writeBindings.add(binding);
    final current = DemoSkillApiService.hashOf(disk ?? initial);
    if (expectedHash != null && expectedHash != current) {
      return SkillSaveConflict(current);
    }
    disk = content;
    return SkillSaveOk(DemoSkillApiService.hashOf(content));
  }
}

Future<_FakeSkillService> _pumpEditor(
  WidgetTester tester, {
  String content = _markdown,
  String skillRef = 'analyse',
  Size size = const Size(1400, 900),
  bool viaPush = false,
  SkillBinding? binding,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final service = _FakeSkillService(content);
  await tester.pumpWidget(
    Provider<SkillApiService>.value(
      value: service,
      child: MaterialApp(
        home: viaPush
            ? Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    key: const Key('push'),
                    onPressed: () => SkillEditorScreen.open(context,
                        workspace: _workspace,
                        skillRef: skillRef,
                        binding: binding),
                    child: const Text('go'),
                  ),
                ),
              )
            : SkillEditorScreen(
                workspace: _workspace, skillRef: skillRef, binding: binding),
      ),
    ),
  );
  if (viaPush) {
    await tester.tap(find.byKey(const Key('push')));
  }
  await tester.pumpAndSettle();
  return service;
}

Finder _inPreview(Finder finder) =>
    find.descendant(of: find.byKey(SkillEditorScreen.previewKey), matching: finder);

void main() {
  group('pipeline binding (REQ-UI-117)', () {
    const binding = SkillBinding(pipelineId: 'pl-1', bindingProfile: 'mock');

    testWidgets('read and save both carry the pipeline binding',
        (tester) async {
      final service = await _pumpEditor(tester, binding: binding);
      expect(service.readBindings, [binding]);

      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '# Edited');
      await tester.pump();
      await tester.tap(find.byKey(SkillEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      expect(service.writeBindings, [binding]);
    });

    testWidgets('without a binding the reference opens as a plain reference',
        (tester) async {
      final service = await _pumpEditor(tester);
      expect(service.readBindings, [null]);
    });
  });

  group('preview', () {
    testWidgets('renders source and markdown preview side by side',
        (tester) async {
      await _pumpEditor(tester);
      expect(find.byKey(SkillEditorScreen.sourceFieldKey), findsOneWidget);
      expect(find.byKey(SkillEditorScreen.previewKey), findsOneWidget);
      expect(find.byType(TabBar), findsNothing);
      expect(find.byKey(SkillEditorScreen.pathLabelKey), findsOneWidget);
      expect(_inPreview(find.text('Title')), findsOneWidget);
      expect(_inPreview(find.text('item one')), findsOneWidget);
      expect(_inPreview(find.textContaining('print("hi")')), findsOneWidget);
      expect(_inPreview(find.text('alpha')), findsOneWidget);
      expect(_inPreview(find.textContaining('docs', findRichText: true)),
          findsWidgets);
      expect(_inPreview(find.textContaining('# Title')), findsNothing);
    });

    testWidgets('updates live as the source changes', (tester) async {
      await _pumpEditor(tester);
      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '$_markdown\n## Added');
      await tester.pump();
      expect(_inPreview(find.text('Added')), findsOneWidget);
    });

    testWidgets('inline html is shown as text, never executed', (tester) async {
      await _pumpEditor(tester);
      await tester.enterText(find.byKey(SkillEditorScreen.sourceFieldKey),
          '<script>alert(1)</script>');
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow width switches to source and preview tabs',
        (tester) async {
      await _pumpEditor(tester, size: const Size(390, 844));
      expect(find.byKey(SkillEditorScreen.sourceTabKey), findsOneWidget);
      expect(find.byKey(SkillEditorScreen.previewTabKey), findsOneWidget);
      expect(find.byKey(SkillEditorScreen.previewKey), findsNothing);
      await tester.tap(find.byKey(SkillEditorScreen.previewTabKey));
      await tester.pumpAndSettle();
      expect(_inPreview(find.text('Title')), findsOneWidget);
    });
  });

  group('save', () {
    testWidgets('dirty indicator appears on edit and clears on save',
        (tester) async {
      final service = await _pumpEditor(tester);
      expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
      final saveFinder = find.byKey(SkillEditorScreen.saveButtonKey);
      expect(tester.widget<TextButton>(saveFinder).onPressed, isNull);

      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '# Changed');
      await tester.pump();
      expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsOneWidget);

      await tester.tap(saveFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
      expect(service.writtenHashes.single,
          DemoSkillApiService.hashOf(_markdown));
      expect(service.disk, '# Changed');
    });

    testWidgets('a stale save offers reload, which restores the disk content',
        (tester) async {
      final service = await _pumpEditor(tester);
      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '# Mine');
      await tester.pump();
      service.disk = '# Elsewhere';
      await tester.tap(find.byKey(SkillEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      expect(find.byKey(SkillEditorScreen.conflictDialogKey), findsOneWidget);

      await tester.tap(find.byKey(SkillEditorScreen.conflictReloadKey));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(SkillEditorScreen.sourceFieldKey))
            .controller!
            .text,
        '# Elsewhere',
      );
      expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
    });

    testWidgets('a stale save offers overwrite, which resends without a hash',
        (tester) async {
      final service = await _pumpEditor(tester);
      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '# Mine');
      await tester.pump();
      service.disk = '# Elsewhere';
      await tester.tap(find.byKey(SkillEditorScreen.saveButtonKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SkillEditorScreen.conflictOverwriteKey));
      await tester.pumpAndSettle();
      expect(service.writtenHashes.last, isNull);
      expect(service.disk, '# Mine');
      expect(find.byKey(SkillEditorScreen.dirtyIndicatorKey), findsNothing);
    });
  });

  group('read-only', () {
    testWidgets('shows the reason, hides save and locks the source',
        (tester) async {
      await _pumpEditor(tester, skillRef: 'reference:judge');
      expect(find.byKey(SkillEditorScreen.readOnlyBannerKey), findsOneWidget);
      expect(find.textContaining('ships with the platform'), findsOneWidget);
      expect(find.byKey(SkillEditorScreen.saveButtonKey), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(SkillEditorScreen.sourceFieldKey))
            .readOnly,
        isTrue,
      );
    });
  });

  group('unsaved changes prompt', () {
    Future<_FakeSkillService> dirtyEditor(WidgetTester tester) async {
      final service = await _pumpEditor(tester, viaPush: true);
      await tester.enterText(
          find.byKey(SkillEditorScreen.sourceFieldKey), '# Dirty');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(SkillEditorScreen.unsavedDialogKey), findsOneWidget);
      return service;
    }

    testWidgets('cancel stays on the editor', (tester) async {
      await dirtyEditor(tester);
      await tester.tap(find.byKey(SkillEditorScreen.unsavedCancelKey));
      await tester.pumpAndSettle();
      expect(find.byType(SkillEditorScreen), findsOneWidget);
    });

    testWidgets('discard pops without writing', (tester) async {
      final service = await dirtyEditor(tester);
      await tester.tap(find.byKey(SkillEditorScreen.unsavedDiscardKey));
      await tester.pumpAndSettle();
      expect(find.byType(SkillEditorScreen), findsNothing);
      expect(service.writtenHashes, isEmpty);
    });

    testWidgets('save writes then pops', (tester) async {
      final service = await dirtyEditor(tester);
      await tester.tap(find.byKey(SkillEditorScreen.unsavedSaveKey));
      await tester.pumpAndSettle();
      expect(find.byType(SkillEditorScreen), findsNothing);
      expect(service.disk, '# Dirty');
    });
  });
}
