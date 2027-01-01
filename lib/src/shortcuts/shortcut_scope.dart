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
import 'package:provider/provider.dart';

import 'app_shortcuts.dart';
import 'shortcut_action_registry.dart';
import 'text_field_focus.dart';

/// REQ-UI-085 AC-003/AC-004: the app-level keyboard scope. Wraps a subtree
/// (task-06 mounts this around the shell body) in one [Shortcuts]/[Actions]
/// pair covering every `AppShortcuts.shellActivatorMap` activator, provides
/// the [ShortcutActionRegistry] its [Actions] handler dispatches into, and
/// enforces the text-field suppression rule from a single place so no
/// individual binding has to know about it.
///
/// REQ-UI-097 AC-004 narrows the suppression: an activator fires while a
/// text field has focus when it is modified (Ctrl/Cmd or Alt held), because
/// a modified chord never types a character; an unmodified or Shift-only
/// key stays suppressed so it reaches the field. The activator carries that
/// decision in [AppShortcutIntent.firesInTextField] (undo and redo opt out,
/// since a text field edits with those chords itself). Ids in
/// [WorkbenchShortcutScope.suppressionExemptIds] fire regardless.
class WorkbenchShortcutScope extends StatefulWidget {
  const WorkbenchShortcutScope({super.key, required this.child, this.focusNode});

  final Widget child;

  /// The scope's own focus node, for a host that has to bring focus back inside
  /// when the focused widget is gone; keys only reach the bindings from there.
  final FocusNode? focusNode;

  /// Unmodified ids that still fire while a text field has focus: Escape
  /// closes the launcher, and the function-key region cycle types nothing
  /// and is the only keyboard way out of a multi-line field.
  static const Set<String> suppressionExemptIds = <String>{
    'launcher.cancel',
    'global.focusNextRegion',
    'global.focusPreviousRegion',
  };

  @override
  State<WorkbenchShortcutScope> createState() => _WorkbenchShortcutScopeState();
}

class _WorkbenchShortcutScopeState extends State<WorkbenchShortcutScope> {
  final _registrar = ShortcutActionRegistry();

  @override
  Widget build(BuildContext context) {
    return Provider<ShortcutActionRegistry>.value(
      value: _registrar,
      child: Shortcuts(
        shortcuts: AppShortcuts.shellActivatorMap,
        child: Actions(
          actions: <Type, Action<Intent>>{
            AppShortcutIntent: _DispatchShortcutAction(_registrar),
          },
          child: Focus(
            focusNode: widget.focusNode,
            autofocus: true,
            canRequestFocus: true,
            skipTraversal: true,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Dispatches an [AppShortcutIntent] into a [ShortcutActionRegistry], applying
/// the AC-004 text-field suppression rule via [consumesKey] rather than in
/// [invoke] -- returning `false` there is what tells the framework NOT to
/// mark the underlying key event as handled, so a suppressed shortcut's key
/// combination still reaches the focused text field as an ordinary
/// keystroke instead of being swallowed. See `isTextFieldFocused`'s own doc
/// comment for the two ids this suppression never applies to.
class _DispatchShortcutAction extends Action<AppShortcutIntent> {
  _DispatchShortcutAction(this._registrar);

  final ShortcutActionRegistry _registrar;

  bool _isSuppressed(AppShortcutIntent intent) {
    if (intent.firesInTextField ||
        WorkbenchShortcutScope.suppressionExemptIds.contains(intent.actionId)) {
      return false;
    }
    return isTextFieldFocused();
  }

  @override
  bool consumesKey(AppShortcutIntent intent) => !_isSuppressed(intent);

  @override
  Object? invoke(AppShortcutIntent intent) {
    if (_isSuppressed(intent)) return null;
    _registrar.invoke(intent.actionId);
    return null;
  }
}
