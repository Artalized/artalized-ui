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

// REQ-UI-097 AC-009: skeleton shimmer and toast animations are disabled when
// MediaQuery.disableAnimations is set.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app({required bool disableAnimations, required Widget child}) {
  return MaterialApp(
    builder: (context, appChild) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(disableAnimations: disableAnimations),
      child: appChild!,
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  group('SkeletonList shimmer', () {
    testWidgets('runs by default', (tester) async {
      await tester.pumpWidget(
        _app(disableAnimations: false, child: const SkeletonList()),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.binding.hasScheduledFrame, isTrue);
    });

    testWidgets('stops when animations are disabled', (tester) async {
      await tester.pumpWidget(
        _app(disableAnimations: true, child: const SkeletonList()),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('stops when the setting turns on while mounted', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(disableAnimations: false, child: const SkeletonList()),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue);

      await tester.pumpWidget(
        _app(disableAnimations: true, child: const SkeletonList()),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('run event toast', () {
    final notification = RunEventNotification(
      id: 'n1',
      kind: RunEventKind.finished,
      runId: 'run-1',
      pipelineId: 'pipeline-1',
      pipelineName: 'Demo Pipeline',
      runLabel: '#1',
    );

    Widget host() => Stack(
      children: [
        RunEventToastHost(
          notifications: [notification],
          onOpenRun: (_) {},
          onDismissed: (_) {},
          autoDismissAfter: Duration.zero,
        ),
      ],
    );

    testWidgets('slides and fades in by default', (tester) async {
      await tester.pumpWidget(_app(disableAnimations: false, child: host()));

      // Mid-animation: the toast is not fully opaque yet.
      await tester.pump(const Duration(milliseconds: 50));
      final opacity = tester.widget<AnimatedOpacity>(
        find.byType(AnimatedOpacity).first,
      );
      expect(opacity.opacity, lessThan(1));
      await tester.pumpAndSettle();
    });

    testWidgets('appears at once when animations are disabled', (tester) async {
      await tester.pumpWidget(_app(disableAnimations: true, child: host()));
      await tester.pump();

      final opacity = tester.widget<AnimatedOpacity>(
        find.byType(AnimatedOpacity).first,
      );
      expect(opacity.opacity, 1);
      expect(opacity.duration, Duration.zero);
      final slide = tester.widget<AnimatedSlide>(
        find.byType(AnimatedSlide).first,
      );
      expect(slide.offset, Offset.zero);
      expect(slide.duration, Duration.zero);
    });
  });
}
