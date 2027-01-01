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

// REQ-UI-082 AC-006: a reusable drag handle shared by the sidebar (width,
// [Axis.horizontal]) and the bottom panel (height, [Axis.vertical]) --
// one widget for both so the clamping and cursor logic is written once
// rather than duplicated (and drifting) between two implementations.
//
// Reports the resulting extent live via [onChanged] as the drag proceeds
// (so the region visibly resizes with the pointer), and once more via
// [onDragEnd] when the gesture completes -- the caller persists only in
// [onDragEnd], never on every drag frame: a `shared_preferences` write hits
// the platform channel, and doing that per pointer-move visibly jars the
// drag on the Linux desktop engine.
class ResizableSplitter extends StatefulWidget {
  const ResizableSplitter({
    super.key,
    required this.axis,
    required this.extent,
    required this.minExtent,
    required this.maxExtent,
    required this.onChanged,
    this.onDragEnd,
    this.invert = false,
    this.thickness = 6,
  });

  /// [Axis.horizontal] resizes a width by a horizontal drag (the sidebar's
  /// right edge); [Axis.vertical] resizes a height by a vertical drag (the
  /// bottom panel's top edge).
  final Axis axis;

  /// The extent (width or height) this drag starts from.
  final double extent;
  final double minExtent;
  final double maxExtent;

  /// Called with the new, already-clamped extent on every drag update.
  final ValueChanged<double> onChanged;

  /// Called once, with the final clamped extent, when the drag ends --
  /// the caller's persistence hook.
  final ValueChanged<double>? onDragEnd;

  /// When true, a drag in the positive axis direction *decreases* the
  /// extent instead of increasing it. The bottom panel's splitter sits on
  /// its top edge, where a downward drag (positive dy) shrinks the panel,
  /// the opposite of the sidebar's right-edge splitter (positive dx grows
  /// the sidebar).
  final bool invert;

  final double thickness;

  @override
  State<ResizableSplitter> createState() => _ResizableSplitterState();
}

class _ResizableSplitterState extends State<ResizableSplitter> {
  late double _liveExtent;

  @override
  void initState() {
    super.initState();
    _liveExtent = widget.extent;
  }

  void _onDragStart() {
    _liveExtent = widget.extent;
  }

  void _onDragUpdate(double rawDelta) {
    final delta = widget.invert ? -rawDelta : rawDelta;
    final next = (_liveExtent + delta).clamp(
      widget.minExtent,
      widget.maxExtent,
    );
    _liveExtent = next;
    widget.onChanged(next);
  }

  void _onDragEnd() {
    widget.onDragEnd?.call(_liveExtent);
  }

  @override
  Widget build(BuildContext context) {
    final horizontal = widget.axis == Axis.horizontal;
    return MouseRegion(
      cursor: horizontal
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: horizontal ? (_) => _onDragStart() : null,
        onHorizontalDragUpdate: horizontal
            ? (details) => _onDragUpdate(details.delta.dx)
            : null,
        onHorizontalDragEnd: horizontal ? (_) => _onDragEnd() : null,
        onVerticalDragStart: horizontal ? null : (_) => _onDragStart(),
        onVerticalDragUpdate: horizontal
            ? null
            : (details) => _onDragUpdate(details.delta.dy),
        onVerticalDragEnd: horizontal ? null : (_) => _onDragEnd(),
        child: SizedBox(
          width: horizontal ? widget.thickness : null,
          height: horizontal ? null : widget.thickness,
          child: const ColoredBox(color: AppColors.transparent),
        ),
      ),
    );
  }
}
