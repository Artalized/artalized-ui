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

// The compact shell's destination body (Overview, Runs, Launch lists) must reach
// the accessibility tree. CompactContentHost keeps a nested Navigator mounted
// above it, and that Navigator's placeholder route blocks the semantics of
// everything painted before it unless it is excluded while no detail is open.

import 'package:artalized_ui/src/shell/compact/compact_content_host.dart';
import 'package:artalized_ui/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget _host(GlobalKey<CompactContentHostState> hostKey) {
  return MaterialApp(
    theme: buildDarkAppTheme(),
    home: Scaffold(
      body: CompactContentHost(
        key: hostKey,
        bodyBuilder: (_) => ListView(
          children: [
            ListTile(title: const Text('review-gate'), onTap: () {}),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the destination body is in the semantics tree while no detail is open',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final hostKey = GlobalKey<CompactContentHostState>();
    await tester.pumpWidget(_host(hostKey));

    expect(find.semantics.byLabel('review-gate'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('an open detail is in the semantics tree and covers the body',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final hostKey = GlobalKey<CompactContentHostState>();
    await tester.pumpWidget(_host(hostKey));

    hostKey.currentState!.openDetail(
      id: 'detail',
      title: 'Run monitor',
      builder: (_) => const Scaffold(body: Center(child: Text('Waiting for you'))),
    );
    await tester.pumpAndSettle();

    expect(find.semantics.byLabel('Waiting for you'), findsOneWidget);
    expect(find.semantics.byLabel('review-gate'), findsNothing);
    semantics.dispose();
  });

  testWidgets('a live title follows its source while the detail is open', (
    tester,
  ) async {
    final hostKey = GlobalKey<CompactContentHostState>();
    final name = ValueNotifier<String>('a28d13f9');
    addTearDown(name.dispose);
    await tester.pumpWidget(
      ListenableProvider<ValueNotifier<String>>.value(
        value: name,
        child: _host(hostKey),
      ),
    );
    hostKey.currentState!.openDetail(
      id: 'detail',
      title: name.value,
      liveTitle: (context) => context.watch<ValueNotifier<String>>().value,
      builder: (_) => const Scaffold(),
    );
    await tester.pumpAndSettle();
    expect(find.text('a28d13f9'), findsOneWidget);

    name.value = 'long-form';
    await tester.pumpAndSettle();
    expect(find.text('long-form'), findsOneWidget);
    expect(find.text('a28d13f9'), findsNothing);

    hostKey.currentState!.closeTopDetail();
    await tester.pumpAndSettle();
    expect(find.text('long-form'), findsNothing);
  });
}
