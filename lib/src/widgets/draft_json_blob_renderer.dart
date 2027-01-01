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

import '../models/hitl_draft.dart';
import '../theme/app_tokens.dart';

// Renders a [JsonBlobDraft] as a collapsible JSON tree widget (AC-004).
// Objects and arrays are shown as initially-expanded [ExpansionTile]s;
// primitives are plain text rows.
class DraftJsonBlobRenderer extends StatelessWidget {
  static const contentKey = Key('draft-json-blob-renderer');

  const DraftJsonBlobRenderer({super.key, required this.draft});

  final JsonBlobDraft draft;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: contentKey,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: _JsonNode(value: draft.data),
    );
  }
}

// Recursive widget that renders a single JSON value (object, array, or
// primitive). Objects and arrays are expandable; the root is always expanded.
class _JsonNode extends StatelessWidget {
  const _JsonNode({required this.value, this.label});

  final dynamic value;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final monoStyle = AppTypeScale.code.copyWith(color: tokens.colors.text);
    final keyStyle = monoStyle.copyWith(
      color: tokens.code.key,
      fontWeight: FontWeight.w600,
    );
    final punctuationStyle = monoStyle.copyWith(color: tokens.code.punctuation);

    if (value is Map) {
      final map = value as Map;
      final header = label != null ? '$label: {…}' : '{…}';
      return _CollapsibleNode(
        header: header,
        headerStyle: label != null ? keyStyle : punctuationStyle,
        children: map.entries
            .map((e) => _JsonNode(value: e.value, label: e.key.toString()))
            .toList(growable: false),
      );
    }

    if (value is List) {
      final list = value as List;
      final header = label != null ? '$label: […]' : '[…]';
      return _CollapsibleNode(
        header: header,
        headerStyle: label != null ? keyStyle : punctuationStyle,
        children: list
            .asMap()
            .entries
            .map((e) => _JsonNode(value: e.value, label: '[${e.key}]'))
            .toList(growable: false),
      );
    }

    final displayValue = value == null ? 'null' : value.toString();
    final isPrimitiveNumberLike =
        value == null || value is num || value is bool;
    final valueStyle = isPrimitiveNumberLike
        ? monoStyle.copyWith(color: tokens.code.number)
        : monoStyle.copyWith(color: tokens.code.string);
    final text = label != null ? '$label: $displayValue' : displayValue;
    final style = label != null ? keyStyle : valueStyle;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: label != null
          ? RichText(
              text: TextSpan(
                style: style,
                children: [
                  TextSpan(text: '$label: '),
                  TextSpan(
                    text: displayValue,
                    style: valueStyle,
                  ),
                ],
              ),
            )
          : Text(text, style: valueStyle),
    );
  }
}

class _CollapsibleNode extends StatefulWidget {
  const _CollapsibleNode({
    required this.header,
    required this.children,
    this.headerStyle,
  });

  final String header;
  final List<Widget> children;
  final TextStyle? headerStyle;

  @override
  State<_CollapsibleNode> createState() => _CollapsibleNodeState();
}

class _CollapsibleNodeState extends State<_CollapsibleNode> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Row(
            children: [
              Icon(
                _expanded ? Icons.expand_more : Icons.chevron_right,
                size: 14,
                color: context.tokens.colors.textMuted,
              ),
              const SizedBox(width: AppSpacing.xxs),
              Text(widget.header, style: widget.headerStyle),
            ],
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: widget.children,
            ),
          ),
      ],
    );
  }
}
