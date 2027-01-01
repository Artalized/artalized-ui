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

import '../models/node_overlay.dart';
import '../theme/app_tokens.dart';

// REQ-UI-119: the marker a node carries when a project overlay set part of its
// agent context. One widget serves the run monitor's node detail and the
// editor's node property panel, so the two surfaces cannot drift. It names the
// overlay file, then for every changed field the entry that set the value
// (pipeline level or node level), the base value the pack declared ("none" when
// it declared nothing) beside the effective value. Read-only: an overlay is
// edited as a file, never here.
class OverlayMarker extends StatelessWidget {
  const OverlayMarker({super.key, required this.overlay});

  final NodeOverlay overlay;

  static const markerKey = Key('overlay-marker');
  static const fileKey = Key('overlay-marker-file');

  static Key changeKey(String field) => Key('overlay-marker-change-$field');
  static Key baseKey(String field) => Key('overlay-marker-base-$field');
  static Key effectiveKey(String field) => Key('overlay-marker-effective-$field');
  static Key entryKey(String field) => Key('overlay-marker-entry-$field');

  // The text a value renders as: "none" when the pack declared nothing, an
  // explicit empty list when the overlay set one, else the bracketed list.
  static String formatValue(List<String>? value) {
    if (value == null) return 'none';
    if (value.isEmpty) return '[] (empty list)';
    return '[${value.join(', ')}]';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.tokens.colors;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.textMuted);
    return Container(
      key: markerKey,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: AppRadius.cardRadius,
        border: Border.all(color: colors.lineStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Set by a project overlay',
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              'Overlay file: ${overlay.file}',
              key: fileKey,
              style: muted,
            ),
          ),
          for (final change in overlay.changes) _change(theme, muted, change),
        ],
      ),
    );
  }

  Widget _change(ThemeData theme, TextStyle? muted, OverlayFieldChange change) {
    final level = change.isNodeLevel ? 'node level' : 'pipeline level';
    return Padding(
      key: changeKey(change.field),
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            change.field,
            style: theme.textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            'Set by ${change.entry} ($level)',
            key: entryKey(change.field),
            style: muted,
          ),
          Text(
            'Base: ${formatValue(change.base)}',
            key: baseKey(change.field),
            style: theme.textTheme.bodySmall,
          ),
          Text(
            'Effective: ${formatValue(change.effective)}',
            key: effectiveKey(change.field),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
