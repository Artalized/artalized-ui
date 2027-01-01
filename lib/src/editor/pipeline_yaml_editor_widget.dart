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

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yaml/yaml.dart';

import '../models/editor_pipeline.dart' show removedScriptWithContextType;
import '../models/review_report.dart';
import '../theme/app_tokens.dart';
import 'pipeline_yaml_parser.dart'
    show
        hitlRemovedMessage,
        logicRenamedMessage,
        scriptWithContextRemovedMessage;
import 'review_finding_line_resolver.dart';
import 'review_findings_panel.dart' show severityColor, severityIcon;
import 'yaml_syntax_highlighter.dart';

// Line-height metrics shared verbatim between the editor `TextField` and the
// gutter column: any mismatch drifts the line numbers off their rows after a
// few lines, since the drift compounds per line. Sourced from
// `AppTypeScale.code` (REQ-UI-101) rather than a bespoke `'monospace'`
// literal, so the editor body reads the same code face as every other
// multi-line code block.
// Mirrors `AppTypeScale.code`'s fontSize/height verbatim; a `const` context
// cannot read `AppTypeScale.code.fontSize` (property access on a const
// instance is not itself a constant expression), so these stay literals
// kept in lockstep with that style.
const _kEditorFontSize = 12.0;
const _kEditorLineHeight = 1.5;
const _kEditorTextStyle = AppTypeScale.code;
const _kGutterWidth = 48.0;

// YAML text editor with schema validation and inline error markers (AC-006),
// syntax highlighting and a line-number gutter (AC-002), and gutter finding
// markers plus jump-to-line (AC-002/AC-003).
class PipelineYamlEditorWidget extends StatefulWidget {
  const PipelineYamlEditorWidget({
    super.key,
    required this.yamlText,
    required this.onChanged,
    this.findings = const [],
    this.jumpToLine,
    this.readOnly = false,
  });

  final String yamlText;
  final ValueChanged<String> onChanged;

  // REQ-UI-102 AC-1: renders the underlying `TextField` with `readOnly:
  // true` so a read-only pipeline's YAML view cannot be typed into, while
  // staying scrollable/selectable for inspection.
  final bool readOnly;

  /// Review findings to mark in the gutter, resolved to a line via
  /// [resolveFindingLine] internally. Optional so standalone mounts (and
  /// the existing tests) with no findings behave exactly as before.
  final List<ReviewFinding> findings;

  /// Notifies with the 1-based line to scroll to and highlight. Set back to
  /// `null` by the caller has no effect (the last non-null value is what
  /// triggers a jump); this widget listens for value changes, not for a
  /// specific transition, so re-sending the same line does nothing -- the
  /// caller should not need to send it twice. A [ValueListenable] was
  /// chosen over a `GlobalKey`-reachable method or a plain `highlightLine`
  /// field because it lets the host (task-10) drive a jump imperatively
  /// from either the canvas or the findings panel without needing a
  /// `GlobalKey<State>` handle on this widget.
  final ValueListenable<int?>? jumpToLine;

  static const editorKey = Key('pipeline-yaml-editor');
  static const errorBannerKey = Key('pipeline-yaml-error');
  static const gutterKey = Key('pipeline-yaml-gutter');
  static const highlightedLineKey = Key('pipeline-yaml-highlighted-line');

  static Key gutterLineKey(int line) => Key('pipeline-yaml-gutter-line-$line');

  static Key findingMarkerKey(int line) =>
      Key('pipeline-yaml-finding-marker-$line');

  @override
  State<PipelineYamlEditorWidget> createState() =>
      _PipelineYamlEditorWidgetState();
}

class _PipelineYamlEditorWidgetState extends State<PipelineYamlEditorWidget> {
  late final YamlHighlightingController _controller;
  // The text owns its scroll position and the gutter follows it. One shared
  // controller cannot serve both: EditableText reads `.position` to reveal the
  // caret, which asserts when two scroll views are attached.
  late final ScrollController _textScrollController;
  late final ScrollController _gutterScrollController;
  Map<String, dynamic>? _schema;
  String? _validationError;
  int? _highlightedLine;

  @override
  void initState() {
    super.initState();
    _controller = YamlHighlightingController(text: widget.yamlText);
    _textScrollController = ScrollController()..addListener(_syncGutter);
    _gutterScrollController = ScrollController();
    widget.jumpToLine?.addListener(_onJumpRequested);
    _loadSchema();
  }

  @override
  void didUpdateWidget(covariant PipelineYamlEditorWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.yamlText != widget.yamlText &&
        _controller.text != widget.yamlText) {
      _controller.text = widget.yamlText;
      _validate(widget.yamlText);
    }
    if (oldWidget.jumpToLine != widget.jumpToLine) {
      oldWidget.jumpToLine?.removeListener(_onJumpRequested);
      widget.jumpToLine?.addListener(_onJumpRequested);
    }
  }

  @override
  void dispose() {
    widget.jumpToLine?.removeListener(_onJumpRequested);
    _controller.dispose();
    _textScrollController.dispose();
    _gutterScrollController.dispose();
    super.dispose();
  }

  void _onJumpRequested() {
    final line = widget.jumpToLine?.value;
    if (line == null) return;
    setState(() => _highlightedLine = line);
    final lineHeight = _kEditorFontSize * _kEditorLineHeight;
    final target = (line - 1) * lineHeight;
    // The gutter follows through _syncGutter.
    if (!_textScrollController.hasClients) return;
    final maxOffset = _textScrollController.position.maxScrollExtent;
    _textScrollController.animateTo(
      target.clamp(0.0, maxOffset),
      duration: AppMotion.panel,
      curve: Curves.easeOut,
    );
  }

  void _syncGutter() {
    if (!_gutterScrollController.hasClients) return;
    final gutterMax = _gutterScrollController.position.maxScrollExtent;
    final offset = _textScrollController.offset.clamp(0.0, gutterMax);
    if (_gutterScrollController.offset != offset) {
      _gutterScrollController.jumpTo(offset);
    }
  }

  // Line -> worst severity among the findings that resolve to it, per
  // AC-002's "one marker at the worst severity" rule. Recomputed on every
  // build from the (typically tiny) findings list rather than cached, since
  // findings and yamlText change together infrequently.
  Map<int, ReviewFinding> _findingsByLine() {
    final byLine = <int, ReviewFinding>{};
    for (final finding in widget.findings) {
      final line = resolveFindingLine(
        yamlText: widget.yamlText,
        nodeId: finding.nodeId,
      );
      if (line == null) continue;
      final existing = byLine[line];
      if (existing == null || _rank(finding.severity) < _rank(existing.severity)) {
        byLine[line] = finding;
      }
    }
    return byLine;
  }

  int _rank(ReviewSeverity severity) {
    switch (severity) {
      case ReviewSeverity.fatal:
        return 0;
      case ReviewSeverity.warning:
        return 1;
      case ReviewSeverity.info:
        return 2;
      case ReviewSeverity.unknown:
        return 3;
    }
  }

  int _countAtLine(int line) {
    var count = 0;
    for (final finding in widget.findings) {
      final l = resolveFindingLine(yamlText: widget.yamlText, nodeId: finding.nodeId);
      if (l == line) count++;
    }
    return count;
  }

  Future<void> _loadSchema() async {
    try {
      final jsonString =
          await rootBundle.loadString('assets/pipeline.schema.json');
      setState(() {
        _schema = jsonDecode(jsonString) as Map<String, dynamic>;
      });
      _validate(_controller.text);
    } catch (_) {
      // Schema unavailable — validation disabled silently.
    }
  }

  void _validate(String text) {
    if (text.trim().isEmpty) {
      setState(() => _validationError = null);
      return;
    }

    try {
      final parsed = loadYaml(text);
      if (parsed is! Map) {
        setState(
            () => _validationError = 'Expected a YAML document with a map');
        return;
      }

      // Structural schema checks (lightweight — no jsonschema in Flutter).
      if (_schema != null) {
        final errors = <String>[];
        final requiredKeys =
            (_schema!['required'] as List?)?.cast<String>() ?? [];
        for (final key in requiredKeys) {
          if (!parsed.containsKey(key)) {
            errors.add("Missing required key: '$key'");
          }
        }

        if (parsed.containsKey('pipeline') && parsed['pipeline'] is Map) {
          final pipeline = parsed['pipeline'] as Map;
          final pipelineSchema =
              _schema!['properties']?['pipeline'] as Map<String, dynamic>?;
          if (pipelineSchema != null) {
            final pRequired =
                (pipelineSchema['required'] as List?)?.cast<String>() ?? [];
            for (final key in pRequired) {
              if (!pipeline.containsKey(key)) {
                errors.add("Missing required key: 'pipeline.$key'");
              }
            }
          }

          if (pipeline.containsKey('nodes') && pipeline['nodes'] is Map) {
            final nodesMap = pipeline['nodes'] as Map;
            for (final entry in nodesMap.entries) {
              if (entry.value is Map) {
                final nodeData = entry.value as Map;
                if (!nodeData.containsKey('type')) {
                  errors.add(
                      "Node '${entry.key}': missing required field 'type'");
                } else {
                  final nodeType = nodeData['type'];
                  // REQ-UI-033 AC-005: `hitl` was removed (REQ-PIPELINE-027)
                  // -- collapsed into `script`/`agent` + `interactive: true`.
                  // Called out explicitly (rather than falling into the
                  // generic "unknown type" branch below) so this advisory
                  // banner uses the exact same shared wording as the parser's
                  // registration-error rejection (see hitlRemovedMessage).
                  if (nodeType == 'hitl') {
                    errors.add(hitlRemovedMessage(entry.key.toString()));
                  } else if (nodeType == removedScriptWithContextType) {
                    errors.add(
                        scriptWithContextRemovedMessage(entry.key.toString()));
                  } else if (nodeType == 'logic') {
                    errors.add(logicRenamedMessage(entry.key.toString()));
                  } else {
                    // Mirrors the authoritative server-side node-type enum.
                    // REQ-EXTENSION-026: was already stale before this
                    // requirement (missing 'review' -- REQ-BUG-005); repaired
                    // here as its own bounded fix, called out in the PR.
                    const validTypes = [
                      'script',
                      'agent',
                      'agent_router',
                      'watch',
                      'start',
                      'pipeline',
                      'fan-out',
                      'merge',
                      'review',
                    ];
                    if (!validTypes.contains(nodeType)) {
                      errors.add(
                          "Node '${entry.key}': unknown type '$nodeType'");
                    }
                  }
                }
              }
            }
          }
        }

        setState(() {
          _validationError = errors.isEmpty ? null : errors.join('\n');
        });
        return;
      }

      setState(() => _validationError = null);
    } on YamlException catch (e) {
      setState(() => _validationError = 'YAML syntax error: ${e.message}');
    } catch (e) {
      setState(() => _validationError = 'Validation error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_validationError != null)
          Container(
            key: PipelineYamlEditorWidget.errorBannerKey,
            padding: const EdgeInsets.all(AppSpacing.md),
            color: Theme.of(context).colorScheme.errorContainer,
            child: Text(
              _validationError!,
              style: AppTypeScale.body.copyWith(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                key: PipelineYamlEditorWidget.gutterKey,
                width: _kGutterWidth,
                child: ListView.builder(
                  key: const PageStorageKey('pipeline-yaml-gutter-list'),
                  controller: _gutterScrollController,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(top: AppSpacing.lg),
                  itemCount: _lineCount(_controller.text),
                  itemBuilder: (context, index) => _gutterLine(context, index + 1),
                ),
              ),
              Expanded(
                child: TextField(
                  key: PipelineYamlEditorWidget.editorKey,
                  controller: _controller,
                  scrollController: _textScrollController,
                  readOnly: widget.readOnly,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: _kEditorTextStyle,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.all(AppSpacing.lg),
                  ),
                  onChanged: (text) {
                    _validate(text);
                    setState(() {});
                    widget.onChanged(text);
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  int _lineCount(String text) => '\n'.allMatches(text).length + 1;

  Widget _gutterLine(BuildContext context, int line) {
    final tokens = context.tokens;
    final findingsByLine = _findingsByLine();
    final finding = findingsByLine[line];
    final isHighlighted = _highlightedLine == line;
    final lineHeight = _kEditorFontSize * _kEditorLineHeight;
    return Container(
      key: PipelineYamlEditorWidget.gutterLineKey(line),
      height: lineHeight,
      // accent: highlighted line marks the finding the user selected (focus).
      color: isHighlighted ? tokens.colors.accent.withValues(alpha: 0.12) : null,
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (finding != null)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: Tooltip(
                message: _countAtLine(line) > 1
                    ? '${finding.message} (+${_countAtLine(line) - 1} more)'
                    : finding.message,
                // REQ-UI-097 AC-008: the marker is the severity's glyph, not
                // a bare coloured dot.
                child: Icon(
                  severityIcon(finding.severity),
                  key: PipelineYamlEditorWidget.findingMarkerKey(line),
                  size: 10,
                  color: severityColor(finding.severity, tokens),
                ),
              ),
            ),
          Text(
            '$line',
            key: isHighlighted
                ? PipelineYamlEditorWidget.highlightedLineKey
                : null,
            style: _kEditorTextStyle.copyWith(color: tokens.colors.textFaint),
          ),
        ],
      ),
    );
  }
}
