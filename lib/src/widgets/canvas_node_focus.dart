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

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_tokens.dart';
import 'focus_ring.dart';

/// REQ-UI-097 AC-001: makes one canvas node keyboard- and screen-reader
/// accessible. The node takes keyboard focus in laid-out DAG order
/// ([focusOrder], via an ordered traversal group on the canvas), shows the
/// 2 px focus ring while focused, runs [onActivate] on Enter or Space --
/// exactly the callback a tap runs -- and exposes [semanticLabel] with its
/// selection state as a single button.
///
/// [excludeChildSemantics] folds the card's own text into [semanticLabel]
/// (the run monitor card); the editor card keeps its child semantics so its
/// delete button stays reachable.
class CanvasNodeFocusable extends StatelessWidget {
  const CanvasNodeFocusable({
    super.key,
    required this.semanticLabel,
    required this.selected,
    required this.focusOrder,
    required this.child,
    this.onActivate,
    this.onFocused,
    this.excludeChildSemantics = true,
    this.expanded,
    bool? focusable,
  }) : focusable = focusable ?? onActivate != null;

  final String semanticLabel;
  final bool selected;

  /// Position of this node in the Tab order; lower comes first.
  final double focusOrder;
  final VoidCallback? onActivate;

  /// Called when the node gains focus, so the canvas can scroll it into view.
  final VoidCallback? onFocused;
  final bool excludeChildSemantics;

  /// Whether the item shows its contents; null for one that never does.
  final bool? expanded;

  /// Whether the item takes the focus. An item without [onActivate] does so
  /// only when asked, to have its label read.
  final bool focusable;
  final Widget child;

  static const Map<ShortcutActivator, Intent> _activateShortcuts =
      <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      };

  /// The semantic label: `<name>, <kind label>, <state label>`. A blank
  /// [stateLabel] (an editor node with no runtime state) is left out.
  static String composeLabel({
    required String name,
    required String kindLabel,
    String? stateLabel,
  }) {
    final parts = <String>[name, kindLabel];
    if (stateLabel != null && stateLabel.isNotEmpty) parts.add(stateLabel);
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    return FocusTraversalOrder(
      order: NumericFocusOrder(focusOrder),
      child: Semantics(
        container: true,
        button: onActivate != null,
        selected: selected,
        expanded: expanded,
        label: semanticLabel,
        excludeSemantics: excludeChildSemantics,
        onTap: onActivate,
        child: FocusRing(
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: FocusableActionDetector(
            enabled: focusable,
            shortcuts: _activateShortcuts,
            actions: <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  onActivate?.call();
                  return null;
                },
              ),
            },
            onFocusChange: (focused) {
              if (focused) onFocused?.call();
            },
            child: child,
          ),
        ),
      ),
    );
  }
}

/// REQ-UI-097 AC-009: the smallest hit box, in logical pixels, a canvas
/// control (zoom in/out, reset, fit, node delete) may have.
abstract final class CanvasHitBox {
  static const double minimum = 28;
}

/// The transform that brings a node into a [viewportSize] viewport while
/// keeping the current scale, or null when the node already shows entirely.
/// [nodeRect] is in canvas space; [current] maps canvas space to the
/// viewport. Pure, so the geometry is testable without pumping widgets.
Matrix4? transformToRevealNode({
  required Matrix4 current,
  required Rect nodeRect,
  required Size viewportSize,
}) {
  final visible = MatrixUtils.transformRect(current, nodeRect);
  final viewport = Offset.zero & viewportSize;
  final fullyVisible =
      visible.left >= viewport.left &&
      visible.top >= viewport.top &&
      visible.right <= viewport.right &&
      visible.bottom <= viewport.bottom;
  if (fullyVisible || viewportSize.isEmpty) return null;
  final scale = current.entry(0, 0);
  final center = nodeRect.center;
  final translate = Matrix4.translationValues(
    viewportSize.width / 2 - scale * center.dx,
    viewportSize.height / 2 - scale * center.dy,
    0,
  );
  return translate * Matrix4.diagonal3Values(scale, scale, 1.0);
}
