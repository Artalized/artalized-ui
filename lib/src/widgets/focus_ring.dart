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

import 'package:flutter/widgets.dart';

import '../theme/app_tokens.dart';

/// REQ-UI-097 AC-001/AC-009: the 2 px `focusRing` outline every keyboard
/// focusable row, chip and canvas node shows while a descendant holds
/// keyboard focus. The ring paints in front of [child] without changing its
/// layout, and only while the app is in keyboard (traditional) focus mode,
/// so a mouse click never leaves a ring behind.
class FocusRing extends StatefulWidget {
  const FocusRing({
    super.key,
    required this.child,
    this.borderRadius = BorderRadius.zero,
  });

  final Widget child;
  final BorderRadius borderRadius;

  /// Present in the tree only while the ring is showing.
  static const activeKey = Key('focus-ring-active');

  /// The ring's stroke width.
  static const double width = 2;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final FocusNode _node = FocusNode(
    debugLabel: 'focus-ring',
    skipTraversal: true,
    canRequestFocus: false,
  );
  bool _showRing = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_sync);
    FocusManager.instance.addHighlightModeListener(_onHighlightMode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_onHighlightMode);
    _node.removeListener(_sync);
    _node.dispose();
    super.dispose();
  }

  void _onHighlightMode(FocusHighlightMode mode) => _sync();

  void _sync() {
    final next =
        _node.hasFocus &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    if (next != _showRing && mounted) setState(() => _showRing = next);
  }

  @override
  Widget build(BuildContext context) {
    // The ring is a sibling overlay, never a keyed wrapper around [child]:
    // changing the key of an ancestor would remount [child] and drop the very
    // focus the ring is announcing.
    return Focus(
      focusNode: _node,
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (_showRing)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  key: FocusRing.activeKey,
                  decoration: BoxDecoration(
                    borderRadius: widget.borderRadius,
                    border: Border.all(
                      color: context.tokens.colors.focusRing,
                      width: FocusRing.width,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
