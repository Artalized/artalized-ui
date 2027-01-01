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

import 'package:artalized_ui/src/widgets/app_chrome_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _bannerKey = Key('banner');
const _routeKey = Key('route');

Future<double?> _pumpWithTopInset(WidgetTester tester, double topInset) async {
  double? routeTopPadding;
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          padding: EdgeInsets.only(top: topInset),
          viewPadding: EdgeInsets.only(top: topInset),
        ),
        child: AppChromeFrame(
          banners: const [SizedBox(key: _bannerKey, height: 24)],
          child: Builder(
            key: _routeKey,
            builder: (context) {
              routeTopPadding = MediaQuery.paddingOf(context).top;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ),
  );
  return routeTopPadding;
}

void main() {
  testWidgets('banners sit below a phone status bar instead of under it', (tester) async {
    await _pumpWithTopInset(tester, 30);

    expect(tester.getTopLeft(find.byKey(_bannerKey)).dy, 30);
  });

  testWidgets('the route below the banners does not pad the status bar again', (tester) async {
    final routeTopPadding = await _pumpWithTopInset(tester, 30);

    expect(routeTopPadding, 0);
    expect(tester.getTopLeft(find.byKey(_routeKey)).dy, 30 + 24);
  });

  testWidgets('without a top inset (desktop) the banners start at the top', (tester) async {
    await _pumpWithTopInset(tester, 0);

    expect(tester.getTopLeft(find.byKey(_bannerKey)).dy, 0);
  });
}
