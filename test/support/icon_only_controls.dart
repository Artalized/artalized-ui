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

// REQ-UI-097 AC-002: finds the icon-only controls on screen that lack a
// tooltip or a semantic label. A control is icon-only when it is tappable
// and its subtree draws an icon but no text.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// One icon-only control that fails the sweep, described for a test failure.
class IconOnlyViolation {
  const IconOnlyViolation(this.reason, this.where);

  final String reason;
  final String where;

  @override
  String toString() => '$reason: $where';
}

/// Every onstage icon-only control under the root that has no tooltip or no
/// semantic label. Semantics must be enabled (`tester.ensureSemantics()`).
List<IconOnlyViolation> iconOnlyViolations(WidgetTester tester) {
  final violations = <IconOnlyViolation>[];
  void visit(Element element) {
    final widget = element.widget;
    if (widget is Offstage && widget.offstage) return;
    if (_isTappable(widget) && _isIconOnly(element)) {
      // The outermost control only; its inner InkWell and buttons are the
      // same control.
      if (_isOnstage(element)) {
        final violation = _check(tester, element);
        if (violation != null) violations.add(violation);
      }
      return;
    }
    element.visitChildren(visit);
  }

  visit(tester.binding.rootElement!);
  return violations;
}

IconOnlyViolation? _check(WidgetTester tester, Element element) {
  final widget = element.widget;
  final where = element.debugGetCreatorChain(14);
  final hasOwnTooltip = switch (widget) {
    IconButton() => (widget.tooltip ?? '').isNotEmpty,
    PopupMenuButton() => (widget.tooltip ?? '').isNotEmpty,
    _ => false,
  };
  if (!hasOwnTooltip && !_hasTooltipAncestor(element)) {
    return IconOnlyViolation('icon-only control without a tooltip', where);
  }
  if (!_hasSemanticLabel(tester, element)) {
    return IconOnlyViolation(
      'icon-only control without a semantic label',
      where,
    );
  }
  return null;
}

bool _isTappable(Widget widget) {
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is PopupMenuButton) return widget.enabled;
  if (widget is InkWell) return widget.onTap != null;
  if (widget is GestureDetector) return widget.onTap != null;
  if (widget is ButtonStyleButton) return widget.onPressed != null;
  return false;
}

// Tappable, draws an icon, draws no text.
bool _isIconOnly(Element element) {
  var hasIcon = false;
  var hasText = false;
  void scan(Element child) {
    final widget = child.widget;
    if (widget is Icon || widget is ImageIcon) {
      // An Icon draws its glyph through a RichText of its own.
      hasIcon = true;
      return;
    }
    if (widget is Text || widget is RichText) hasText = true;
    if (!hasText) child.visitChildren(scan);
  }

  scan(element);
  return hasIcon && !hasText;
}

bool _hasTooltipAncestor(Element element) {
  var found = false;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Tooltip && (widget.message ?? '').isNotEmpty) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

// An inactive IndexedStack child is built but never shown.
bool _isOnstage(Element element) {
  var onstage = true;
  Element previous = element;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Offstage && widget.offstage) {
      onstage = false;
      return false;
    }
    final renderObject = ancestor.renderObject;
    if (ancestor is MultiChildRenderObjectElement &&
        renderObject is RenderIndexedStack) {
      var childIndex = -1;
      var position = 0;
      final child = previous;
      ancestor.visitChildren((candidate) {
        if (identical(candidate, child)) childIndex = position;
        position++;
      });
      if (renderObject.index != childIndex) {
        onstage = false;
        return false;
      }
    }
    previous = ancestor;
    return true;
  });
  return onstage;
}

bool _hasSemanticLabel(WidgetTester tester, Element element) {
  // A PopupMenuButton hands its tooltip to its own inner semantics node, which
  // is not the node nearest the button element; the explicit tooltip checked
  // by the caller is that label.
  if (element.widget is PopupMenuButton) return true;
  try {
    final node = tester.getSemantics(
      find.byElementPredicate((candidate) => identical(candidate, element)),
    );
    final data = node.getSemanticsData();
    return data.label.isNotEmpty || data.tooltip.isNotEmpty;
  } on StateError {
    return false;
  }
}
