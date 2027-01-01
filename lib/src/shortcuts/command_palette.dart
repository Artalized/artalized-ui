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
import 'package:flutter/services.dart';

import '../theme/app_tokens.dart';
import 'command_palette_entries.dart';

/// REQ-UI-085 AC-001: the command palette itself -- a search field over a
/// fuzzy-filtered, keyboard-navigable list of [PaletteEntry] rows, opened
/// with Ctrl+K/Cmd+K from any workbench surface (`WorkbenchShortcutsHost`)
/// and closed either by executing a row (Enter) or by Escape (no
/// execution).
///
/// [entries] is a snapshot captured at open time by the caller (see
/// `WorkbenchShortcutsHost._openPalette`) -- this dialog does not itself
/// hold a live subscription to the underlying controllers. A palette is a
/// brief, modal interaction; a row's own entity id is stable regardless,
/// so a change to the underlying data while the palette happens to be open
/// is a rare edge case traded for not wiring a second, dialog-local set of
/// listeners onto controllers this widget does not own.
///
/// Up/Down/Enter/Escape are intercepted via the search field's own
/// [FocusNode.onKeyEvent] -- nearer the focused node than any ancestor
/// `Shortcuts`, and earlier in the dispatch chain than
/// [EditableText]'s own default caret-movement bindings, which is what
/// lets this widget claim those keys instead of moving the caret or
/// inserting a newline.
class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.entries});

  final List<PaletteEntry> entries;

  static const dialogKey = Key('command-palette-dialog');
  static const searchFieldKey = Key('command-palette-search-field');
  static const emptyKey = Key('command-palette-empty');

  static Key rowKey(String entryId) => Key('command-palette-row-$entryId');

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _searchController = TextEditingController();
  late final FocusNode _focusNode;
  final _scrollController = ScrollController();
  List<PaletteEntry> _filtered = const [];
  int _selectedIndex = 0;

  // REQ-UI-097 AC10: one focus node per result row. The arrow-key highlight
  // ([_selectedIndex]) and Tab focus are the same row: focusing a row (Tab,
  // Shift+Tab, a click) moves the highlight to it, and Tab from the search
  // field lands on the highlighted row.
  List<FocusNode> _rowNodes = const [];

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(onKeyEvent: _onKeyEvent);
    // REQ-UI-097 AC3: sorted from the first frame -- an empty query ranks
    // Needs you first the same as a typed one does.
    _setFiltered(filterPaletteEntries(widget.entries, ''));
    _searchController.addListener(_onQueryChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    _disposeRowNodes();
    super.dispose();
  }

  void _disposeRowNodes() {
    for (final node in _rowNodes) {
      node.dispose();
    }
  }

  void _setFiltered(List<PaletteEntry> filtered) {
    _disposeRowNodes();
    _filtered = filtered;
    _rowNodes = List<FocusNode>.generate(
      filtered.length,
      (index) => FocusNode(debugLabel: 'command-palette-row-$index'),
    );
  }

  void _onQueryChanged() {
    setState(() {
      _setFiltered(filterPaletteEntries(widget.entries, _searchController.text));
      _selectedIndex = 0;
    });
  }

  bool get _isRowFocused => _rowNodes.any((node) => node.hasFocus);

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _executeSelected();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    // Tab from the search field lands on the highlighted row, not on
    // whichever row happens to come first.
    if (key == LogicalKeyboardKey.tab &&
        !HardwareKeyboard.instance.isShiftPressed &&
        _filtered.isNotEmpty) {
      _focusRow(_selectedIndex);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // Arrow keys and Escape while a result row has focus; Enter is the row's
  // own activation.
  KeyEventResult _onListKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _moveSelection(int delta) {
    if (_filtered.isEmpty) return;
    final moveFocus = _isRowFocused;
    final next = (_selectedIndex + delta) % _filtered.length;
    setState(() {
      _selectedIndex = next < 0 ? next + _filtered.length : next;
    });
    if (moveFocus) {
      _focusRow(_selectedIndex);
    } else {
      _revealRow(_selectedIndex);
    }
  }

  void _focusRow(int index) {
    if (index < 0 || index >= _rowNodes.length) return;
    _rowNodes[index].requestFocus();
    _revealRow(index);
  }

  void _revealRow(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || index >= _rowNodes.length) return;
      final rowContext = _rowNodes[index].context;
      if (rowContext != null) Scrollable.ensureVisible(rowContext);
    });
  }

  void _executeSelected() {
    if (_selectedIndex < 0 || _selectedIndex >= _filtered.length) return;
    _executeEntry(_filtered[_selectedIndex]);
  }

  // The entry runs once the dialog route has finished leaving. An entry that
  // moves keyboard focus (answering a waiting node puts the cursor in the
  // reply field) would otherwise lose it to the focus the closing dialog
  // hands back to whatever held it before the palette opened.
  void _executeEntry(PaletteEntry entry) {
    final animation = ModalRoute.of(context)?.animation;
    Navigator.of(context).pop();
    if (animation == null || animation.isDismissed) {
      entry.execute();
      return;
    }
    void runWhenDismissed(AnimationStatus status) {
      if (status != AnimationStatus.dismissed) return;
      animation.removeStatusListener(runWhenDismissed);
      entry.execute();
    }

    animation.addStatusListener(runWhenDismissed);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: CommandPalette.dialogKey,
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(
        top: AppSpacing.commandPaletteTopInset,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: TextField(
                key: CommandPalette.searchFieldKey,
                controller: _searchController,
                focusNode: _focusNode,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search projects, pipelines, runs, incidents…',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _executeSelected(),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: _filtered.isEmpty
                  ? const Padding(
                      key: CommandPalette.emptyKey,
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: Text('No matches.'),
                    )
                  : Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _onListKeyEvent,
                      child: ListView(
                        controller: _scrollController,
                        shrinkWrap: true,
                        children: [
                          for (var index = 0; index < _filtered.length; index++)
                            _buildRow(context, index),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, int index) {
    final entry = _filtered[index];
    final selected = index == _selectedIndex;
    final scheme = Theme.of(context).colorScheme;
    // REQ-UI-095 AC-002: `textMuted` (the theme's default
    // ListTile icon/trailing colour) fails 4.5:1 against
    // the tinted `primaryContainer` in the dark theme, so
    // the selected row pins its foregrounds to
    // `onPrimaryContainer` -- measured to clear AA in
    // both themes -- rather than inheriting the ambient
    // (untinted-surface) defaults.
    return Material(
      // accent: keyboard-selected row highlight.
      color: selected ? scheme.primaryContainer : AppColors.transparent,
      child: Semantics(
        selected: selected,
        child: ListTile(
          key: CommandPalette.rowKey(entry.id),
          focusNode: _rowNodes[index],
          onFocusChange: (focused) {
            if (focused && _selectedIndex != index) {
              setState(() => _selectedIndex = index);
            }
          },
          textColor: selected ? scheme.onPrimaryContainer : null,
          iconColor: selected ? scheme.onPrimaryContainer : null,
          leading: Icon(entry.icon),
          title: Text(entry.title),
          subtitle: entry.subtitle == null ? null : Text(entry.subtitle!),
          trailing: Text(
            entry.category,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? scheme.onPrimaryContainer : null,
            ),
          ),
          onTap: () => _executeEntry(entry),
        ),
      ),
    );
  }
}
