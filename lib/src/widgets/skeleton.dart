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

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

// REQ-UI-089 AC-003: skeleton rows replace the centred spinner at the
// projects, pipelines, runs and incidents loading sites (adoption is tasks
// 05-08; this task only defines the mechanism). [SkeletonList] owns a single
// [AnimationController] for the whole list -- not one per row -- so the
// shimmer sweep is one ticker regardless of `rowCount`, and exposes
// [SkeletonList.animate] so a test that cannot settle an infinite repeating
// animation (`pumpAndSettle`) can disable it.

/// A single rounded, `skeleton`-coloured placeholder block.
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({
    super.key,
    required this.width,
    required this.height,
    required this.color,
  });

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: AppRadius.controlRadius,
      ),
    );
  }
}

/// One list-row placeholder: a leading square block plus two stacked line
/// blocks (title ~40% wide, subtitle ~65%), sized to match
/// [AppSpacing.listRowHeightDesktop] so a real row does not visibly jump in
/// when it replaces this placeholder.
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSpacing.listRowHeightDesktop,
      child: Row(
        children: [
          SkeletonBlock(
            width: AppSpacing.listRowHeightDesktop,
            height: AppSpacing.listRowHeightDesktop,
            color: color,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.4,
                  child: SkeletonBlock(width: double.infinity, height: 10, color: color),
                ),
                const SizedBox(height: AppSpacing.xs),
                FractionallySizedBox(
                  widthFactor: 0.65,
                  child: SkeletonBlock(width: double.infinity, height: 8, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A non-scrollable placeholder list of [rowCount] [SkeletonRow]s, driven by
/// a single shared shimmer sweep between `skeleton` and `skeletonHighlight`.
/// Set [animate] to `false` in a widget test where an infinite repeating
/// animation would keep `pumpAndSettle` from ever settling -- the AC asks
/// for skeleton rows, not specifically a shimmer, so a static render is an
/// acceptable fallback.
class SkeletonList extends StatefulWidget {
  const SkeletonList({super.key, this.rowCount = 6, this.animate = true});

  static const Key listKey = Key('skeleton-list');
  static Key rowKey(int index) => Key('skeleton-list-row-$index');

  final int rowCount;
  final bool animate;

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.shimmer,
    );
  }

  // REQ-UI-097 AC-009: the shimmer runs only while the widget asks for it and
  // the platform has not turned animations off (MediaQuery.disableAnimations).
  bool get _shimmers =>
      widget.animate && !MediaQuery.disableAnimationsOf(context);

  void _syncShimmer() {
    if (_shimmers) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncShimmer();
  }

  @override
  void didUpdateWidget(SkeletonList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncShimmer();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final rowColor = _shimmers
            ? Color.lerp(colors.skeleton, colors.skeletonHighlight, _controller.value)!
            : colors.skeleton;

        return ListView.builder(
          key: SkeletonList.listKey,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: widget.rowCount,
          itemBuilder: (context, index) {
            return Padding(
              key: SkeletonList.rowKey(index),
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: SkeletonRow(color: rowColor),
            );
          },
        );
      },
    );
  }
}
