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

import 'house_style.g.dart';

/// The three window-width classes the shell branches its layout on.
///
/// `compact` is the single-column phone layout, `medium` keeps the expanded
/// layout's structure with the sidebar and bottom panel starting collapsed,
/// and `expanded` is today's full rail/sidebar/tabs/bottom-panel layout.
enum AppWidthClass { compact, medium, expanded }

/// The single shared source of the width thresholds every screen classifies
/// against -- no screen hard-codes its own breakpoint.
abstract final class AppBreakpoints {
  /// Below this width the shell is [AppWidthClass.compact].
  static const double compactMax = AppBreakpointWidths.compactMax;

  /// At and above this width the shell is [AppWidthClass.expanded].
  static const double expandedMin = AppBreakpointWidths.expandedMin;

  /// Classifies a window [width] into its [AppWidthClass].
  ///
  /// The lower edge of each band is inclusive: exactly [compactMax] is
  /// `medium`, and exactly [expandedMin] is `expanded`.
  static AppWidthClass classify(double width) {
    if (width < compactMax) {
      return AppWidthClass.compact;
    }
    if (width < expandedMin) {
      return AppWidthClass.medium;
    }
    return AppWidthClass.expanded;
  }
}

/// Convenience accessors for reading the current [AppWidthClass] from a
/// [BuildContext].
extension AppBreakpointsContext on BuildContext {
  /// The [AppWidthClass] for this context's current window width.
  ///
  /// Uses [MediaQuery.sizeOf] rather than `MediaQuery.of` so a consumer only
  /// rebuilds when the size actually changes, matching the accessor
  /// `WorkbenchShell` already uses for its own layout.
  AppWidthClass get widthClass =>
      AppBreakpoints.classify(MediaQuery.sizeOf(this).width);

  /// Whether the current window width classifies as [AppWidthClass.compact].
  bool get isCompact => widthClass == AppWidthClass.compact;

  /// Whether the current window width classifies as [AppWidthClass.expanded].
  bool get isExpanded => widthClass == AppWidthClass.expanded;
}
