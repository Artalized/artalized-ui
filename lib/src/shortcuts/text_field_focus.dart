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

/// REQ-UI-085 AC-004: whether the currently focused widget is (or is
/// inside) a text-editing field -- the general suppression rule every
/// shell-level shortcut obeys except the palette opener (handled as an
/// explicit exception at the call site) and Escape (never routed through
/// the shell dispatcher at all -- the palette and the shortcuts sheet each
/// close on Escape via their own, more-nested key handling, so it never
/// needs a special case here).
///
/// Walks up from [FocusManager.instance.primaryFocus]'s element looking
/// for an [EditableText] ancestor -- the widget every Flutter text field
/// (`TextField`, `TextFormField`, the YAML editor's raw text field, a chat
/// composer) is built on, regardless of its own wrapper.
bool isTextFieldFocused() {
  final element = FocusManager.instance.primaryFocus?.context;
  if (element == null) return false;
  if (element.widget is EditableText) return true;
  var found = false;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget is EditableText) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}
