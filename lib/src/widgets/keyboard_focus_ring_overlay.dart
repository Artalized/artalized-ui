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
import 'package:flutter/scheduler.dart';

import '../theme/app_tokens.dart';
import 'focus_ring.dart';

/// REQ-UI-097 AC-009: one app-wide 2 px `focusRing` for every keyboard
/// focus target that does not paint its own -- each clickable row (an
/// `InkWell`, a `ListTile`) and chip. It draws an outline around the
/// primary focus node while the app is in keyboard (traditional) focus mode,
/// so a row or chip needs no per-widget wrapper to be reachable, and a mouse
/// click never leaves a ring behind.
///
/// A target is left alone when it already shows a focus affordance of its
/// own: text inputs (their focused border), the Material buttons (the
/// theme's focus-ring side), tabs, selection controls and anything inside a
/// [FocusRing]. A node that is not a Tab stop (`skipTraversal`: the canvas
/// and shell scope nodes) never gets a ring either.
class KeyboardFocusRingOverlay extends StatefulWidget {
  const KeyboardFocusRingOverlay({super.key, required this.child});

  final Widget child;

  /// Present in the tree only while a ring is showing.
  static const ringKey = Key('keyboard-focus-ring');

  @override
  State<KeyboardFocusRingOverlay> createState() =>
      _KeyboardFocusRingOverlayState();
}

/// Paints the ring; public so a test can read what was drawn.
class FocusRingPainter extends CustomPainter {
  const FocusRingPainter({required this.rect, required this.color});

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = FocusRing.width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.deflate(FocusRing.width / 2),
        const Radius.circular(AppRadius.control),
      ),
      stroke,
    );
  }

  @override
  bool shouldRepaint(FocusRingPainter oldDelegate) =>
      rect != oldDelegate.rect || color != oldDelegate.color;
}

class _KeyboardFocusRingOverlayState extends State<KeyboardFocusRingOverlay> {
  Rect? _ring;
  bool _updateScheduled = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_scheduleUpdate);
    FocusManager.instance.addHighlightModeListener(_onHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_scheduleUpdate);
    FocusManager.instance.removeHighlightModeListener(_onHighlightMode);
    super.dispose();
  }

  void _onHighlightMode(FocusHighlightMode mode) => _scheduleUpdate();

  // The target's geometry is only valid after layout, so the ring is
  // measured in a post-frame callback; a frame is requested so the callback
  // always runs.
  void _scheduleUpdate() {
    if (_updateScheduled || !mounted) return;
    _updateScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (mounted) _measure();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _measure() {
    final next = _targetRect();
    if (next != _ring) setState(() => _ring = next);
  }

  Rect? _targetRect() {
    if (FocusManager.instance.highlightMode != FocusHighlightMode.traditional) {
      return null;
    }
    final node = FocusManager.instance.primaryFocus;
    final targetContext = node?.context;
    if (node == null ||
        node.skipTraversal ||
        targetContext == null ||
        !targetContext.mounted ||
        !_wantsRing(targetContext)) {
      return null;
    }
    final target = targetContext.findRenderObject();
    final overlay = context.findRenderObject();
    if (target is! RenderBox ||
        overlay is! RenderBox ||
        !target.attached ||
        !target.hasSize ||
        !overlay.attached) {
      return null;
    }
    final inOverlay = MatrixUtils.transformRect(
      target.getTransformTo(overlay),
      Offset.zero & target.size,
    );
    return inOverlay.isEmpty ? null : inOverlay;
  }

  // Whether the focus target lacks a focus affordance of its own.
  bool _wantsRing(BuildContext targetContext) {
    if (_isOwnRingWidget(targetContext.widget)) return false;
    var wanted = true;
    targetContext.visitAncestorElements((ancestor) {
      if (_isOwnRingWidget(ancestor.widget)) {
        wanted = false;
        return false;
      }
      return true;
    });
    return wanted;
  }

  static bool _isOwnRingWidget(Widget widget) =>
      widget is EditableText ||
      widget is FocusRing ||
      widget is ButtonStyleButton ||
      widget is IconButton ||
      widget is SegmentedButton ||
      widget is Tab ||
      widget is Checkbox ||
      widget is Radio ||
      widget is Switch ||
      widget is DropdownMenu ||
      widget is PopupMenuButton;

  @override
  Widget build(BuildContext context) {
    final ring = _ring;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _scheduleUpdate();
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (_) {
          _scheduleUpdate();
          return false;
        },
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (ring != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: KeyboardFocusRingOverlay.ringKey,
                    painter: FocusRingPainter(
                      rect: ring,
                      color: context.tokens.colors.focusRing,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
