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

import 'dart:ui';

// Layout direction for the canvas DAG renderer (AC-003).
enum DagLayoutDirection { topToBottom, leftToRight }

/// Where an open group is drawn. Its header is the top [headerHeight] of
/// [rect].
typedef CanvasGroupFrame = ({Rect rect, double headerHeight});

/// The place of an item among the levels of the group it is drawn in, or of
/// the canvas when [group] is null. [start] and [extent] measure its level
/// along the levels; [isLast] says that nothing in the level comes after it.
typedef CanvasLevelSlot = ({
  String? group,
  int level,
  double start,
  double extent,
  bool isLast,
});

// The geometry [CanvasDagRenderer.computeLayout] produces, by item id: each
// card's top-left origin and size, the frame of each open group, and the level
// of both; then the overall canvas size, and where the retry edges' lanes
// begin.
class CanvasDagLayout {
  const CanvasDagLayout({
    required this.direction,
    required this.positions,
    required this.cardSizes,
    required this.frames,
    required this.levelSlots,
    required this.canvasSize,
    required this.retryLanesStart,
    required this.nodeSpacing,
  });

  /// Distance between two retry lanes, and from the cards to the first.
  static const double retryLaneSpacing = 20.0;

  final DagLayoutDirection direction;
  final Map<String, Offset> positions;
  final Map<String, Size> cardSizes;
  final Map<String, CanvasGroupFrame> frames;
  final Map<String, CanvasLevelSlot> levelSlots;
  final Size canvasSize;

  // The far edge of the widest level, measured across the levels: an x when
  // they run top to bottom, a y when they run left to right.
  final double retryLanesStart;
  final double nodeSpacing;

  /// The card of an item, or the header of an open group: the part a person
  /// focuses and reads. Null for an item that is not drawn.
  Rect? focusRectOf(String itemId) {
    final position = positions[itemId];
    final frame = frames[itemId];
    final Rect? rect;
    if (position != null) {
      rect = position & cardSizes[itemId]!;
    } else if (frame != null) {
      rect = frame.rect.topLeft & Size(frame.rect.width, frame.headerHeight);
    } else {
      rect = null;
    }
    return rect;
  }
}
