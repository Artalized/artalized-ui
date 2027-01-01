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

import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _unavailable = 'This picture cannot be shown.';

// A real 1024 px PNG of the app, served by a real local HTTP server.
final _png = File('assets/brand/artalized-icon-1024.png').readAsBytesSync();

ReviewPromptContent _content(Object? photos, {bool declared = true}) =>
    ReviewPromptContent.fromContentBlocks([
      {
        'type': 'review',
        'producer_node_id': 'producer',
        'in_band_output': jsonEncode({
          'rows': [
            {
              'item': 'Soup',
              'note': 'title: Soup',
              'decision': 'approve',
              'comment': '',
              'photos': ?photos,
            },
          ],
        }),
        'out_of_band_paths': <String>[],
        'decision_form': {
          'rows': 'rows',
          'label': 'item',
          'context': 'note',
          'choice': {
            'key': 'decision',
            'choices': ['approve', 'hold'],
          },
          'text_fields': ['comment'],
          if (declared) 'pictures': 'photos',
        },
      },
    ])!;

Future<List<Object?>> _pump(
  WidgetTester tester,
  ReviewPromptContent content,
) async {
  final approvals = <Object?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ReviewDecisionPanel(
            content: content,
            isDeciding: false,
            errorText: null,
            onApprove: approvals.add,
            onReject: (_) {},
          ),
        ),
      ),
    ),
  );
  return approvals;
}

// Lets the real request and the decoding finish, then draws the result.
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var turn = 0; turn < 100 && !done(); turn++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

Finder _tile(int number) =>
    find.byKey(ReviewDecisionPanel.decisionFormPictureKey(0, number));

bool _isDrawn(WidgetTester tester, Finder within) => tester
    .widgetList<RawImage>(
      find.descendant(of: within, matching: find.byType(RawImage)),
    )
    .any((image) => image.image != null);

Finder _noticeIn(Finder within) =>
    find.descendant(of: within, matching: find.text(_unavailable));

Map<String, String> _picture(
  String url, {
  String caption = 'Step 2',
  String description = '',
}) => {'url': url, 'caption': caption, 'description': description};

void main() {
  late HttpServer server;
  late String base;

  setUp(() async {
    // The test binding answers every request with 400; these tests want the
    // real client against a local server.
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) {
      // A kept-alive connection would leave its idle timer in the test zone.
      request.response.persistentConnection = false;
      if (request.uri.path == '/top.png') {
        request.response.add(_png);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      request.response.close();
    });
  });

  tearDown(() async {
    imageCache.clear();
    imageCache.clearLiveImages();
    await server.close(force: true);
  });

  testWidgets('a picture stands under its row with its caption and '
      'description, and opens large', (tester) async {
    await _pump(
      tester,
      _content([
        _picture(
          '$base/top.png',
          caption: 'Top of the page',
          description: 'The soup in its bowl',
        ),
      ]),
    );
    await _until(tester, () => _isDrawn(tester, _tile(0)));
    expect(find.text('Top of the page'), findsOneWidget);
    expect(find.text('The soup in its bowl'), findsOneWidget);

    await tester.tap(
      find.descendant(of: _tile(0), matching: find.byType(InkWell)),
    );
    await tester.pump();
    final dialog = find.byType(DecisionPictureDialog);
    await _until(tester, () => _isDrawn(tester, dialog));
    expect(
      find.descendant(of: dialog, matching: find.text('The soup in its bowl')),
      findsOneWidget,
    );

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });

  testWidgets('a picture that cannot load says so and is never left out', (
    tester,
  ) async {
    await _pump(
      tester,
      _content([
        _picture('$base/gone.png', caption: 'Step 1'),
        _picture('', caption: 'Step 2'),
        _picture('file:///etc/hostname', caption: 'Step 3'),
        'not a picture',
      ]),
    );
    await _until(tester, () => _noticeIn(_tile(0)).evaluate().isNotEmpty);
    for (var number = 0; number < 4; number++) {
      expect(_noticeIn(_tile(number)), findsOneWidget);
    }
    expect(find.text('Step 1'), findsOneWidget);
    expect(find.text('Step 2'), findsOneWidget);
    expect(find.text('Step 3'), findsOneWidget);
  });

  testWidgets(
    'a row without pictures and a form that declares none show none',
    (tester) async {
      for (final content in [
        _content(null),
        _content(<Object>[]),
        _content([_picture('$base/top.png')], declared: false),
      ]) {
        await _pump(tester, content);
        expect(_tile(0), findsNothing);
        expect(find.text('Soup'), findsOneWidget);
      }
    },
  );

  testWidgets('an edited approval hands the pictures back unchanged', (
    tester,
  ) async {
    final photos = [_picture('')];
    final approvals = await _pump(tester, _content(photos));
    await tester.tap(
      find.byKey(ReviewDecisionPanel.decisionFormChoiceKey(0, 'hold')),
    );
    await tester.tap(find.byKey(ReviewDecisionPanel.approveButtonKey));

    final row = ((approvals.single! as Map)['rows'] as List).single as Map;
    expect(row['decision'], 'hold');
    expect(row['photos'], photos);
  });
}
