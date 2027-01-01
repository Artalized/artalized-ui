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

import 'reference_suggestions.dart';

// REQ-UI-067 AC-006: the single shared reference-autocomplete component every
// reference-accepting field wraps around its own [TextEditingController] and
// [FocusNode]. This widget owns the suggestion overlay and the insertion
// behaviour only — never the field's own appearance, decoration or
// `onChanged` wiring, which stays with the caller via [fieldBuilder]. Task 04
// wires this into the four audited fields (Input, Prompt, Additional
// Context, and its expand modal).
class ReferenceAutocompleteField extends StatefulWidget {
  const ReferenceAutocompleteField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.suggestions,
    required this.mode,
    required this.fieldBuilder,
    this.onReferenceInserted,
  });

  // The field's own controller — created and owned by the call site so
  // seeding on load and re-seeding on `didUpdateWidget` (node switch) stay
  // untouched.
  final TextEditingController controller;
  final FocusNode focusNode;

  // The full, unfiltered candidate list for the node/field currently being
  // edited (built by [buildReferenceSuggestions] at the call site, which
  // knows the edited node id). Filtered here per keystroke.
  final List<ReferenceSuggestion> suggestions;

  final ReferenceInsertionMode mode;

  // Builds the actual visible field (decoration, min/max lines, error text,
  // tooltip, `onChanged`) around the controller/focusNode this widget was
  // given. This widget never constructs its own [TextField].
  final Widget Function(BuildContext, TextEditingController, FocusNode)
      fieldBuilder;

  // Invoked after a suggestion is inserted into [controller], so the call
  // site can run its own `_emitUpdate` / `setState`.
  final ValueChanged<ReferenceSuggestion>? onReferenceInserted;

  // Stable key for the options list, so tests can target the overlay
  // directly instead of relying on text matching alone.
  static const optionsListKey = Key('referenceAutocompleteOptionsList');

  // Stable, content-derived key for one option row (its rendered `display`
  // string), so tests can target a specific suggestion.
  static Key optionKey(String display) =>
      Key('referenceAutocompleteOption:$display');

  @override
  State<ReferenceAutocompleteField> createState() =>
      _ReferenceAutocompleteFieldState();
}

class _ReferenceAutocompleteFieldState
    extends State<ReferenceAutocompleteField> {
  // The field's text/selection as of the last `optionsBuilder` call (i.e.
  // immediately before a pick). RawAutocomplete's own `_select` overwrites
  // `widget.controller`'s value to the bare `displayStringForOption` form
  // *before* invoking `onSelected`, so by the time `_handleSelected` below
  // runs, the controller no longer holds the pre-selection text a caret
  // offset into it would mean anything against. `inlineToken` mode needs
  // that pre-selection text and caret to find the partial token being
  // replaced, so it is captured here instead of read live from the
  // controller.
  TextEditingValue _lastKnownValue = TextEditingValue.empty;

  // Derives the filter query from [ReferenceAutocompleteField.mode]:
  // `wholeField` filters on the entire trimmed field text; `inlineToken`
  // filters only on the partial `${...}` token under the caret, and returns
  // no options at all outside such a token so ordinary prose never pops the
  // overlay (Task 03 rationale).
  Iterable<ReferenceSuggestion> _optionsFor(TextEditingValue value) {
    _lastKnownValue = value;
    if (widget.mode == ReferenceInsertionMode.wholeField) {
      return filterReferenceSuggestions(widget.suggestions, value.text);
    }
    final token = referenceTokenAtCaret(value.text, value.selection.baseOffset);
    if (token == null) return const [];
    return filterReferenceSuggestions(widget.suggestions, token.query);
  }

  void _handleSelected(ReferenceSuggestion suggestion) {
    if (widget.mode == ReferenceInsertionMode.wholeField) {
      final text = suggestion.bareForm;
      widget.controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    } else {
      final result = insertInlineReference(
        _lastKnownValue.text,
        _lastKnownValue.selection.baseOffset,
        suggestion,
      );
      widget.controller.value = TextEditingValue(
        text: result.text,
        selection: TextSelection.collapsed(offset: result.caret),
      );
    }
    widget.onReferenceInserted?.call(suggestion);
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<ReferenceSuggestion>(
      textEditingController: widget.controller,
      focusNode: widget.focusNode,
      optionsBuilder: _optionsFor,
      displayStringForOption: (suggestion) => suggestion.display,
      onSelected: _handleSelected,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        // Two raw-hardware-key bindings RawAutocomplete does not wire up on
        // its own, because [ReferenceAutocompleteField.fieldBuilder]'s fixed
        // signature (no `onFieldSubmitted` slot -- each call site keeps its
        // own `onChanged`/decoration untouched) means the caller's `TextField`
        // never receives `onSubmitted: onFieldSubmitted`, and a hardware
        // Enter key event does not itself invoke a field's `onSubmitted`
        // (that only fires via the IME "done" action -- see
        // `EditableText.onSubmitted`'s own doc comment):
        //
        //  - Enter selects the highlighted option. Calling
        //    [onFieldSubmitted] directly reuses RawAutocomplete's own
        //    highlighted-option selection (`_onFieldSubmitted`) rather than
        //    reimplementing it.
        //  - Escape dismisses the overlay without touching [controller.text]
        //    (AC-005). [DismissIntent] is what RawAutocomplete's own
        //    `_actionMap` binds internally to hide the options view;
        //    invoking it explicitly here does not depend on an ambient
        //    Escape-to-DismissIntent shortcut existing above this widget.
        //
        // `Actions.invoke` walks upward from the context it is given, so the
        // Escape binding needs a context nested *inside* RawAutocomplete's
        // own `Actions(actions: _actionMap, ...)` wrapper -- the outer
        // `context` this builder receives sits above that wrapper. [Builder]
        // supplies one at the right depth.
        return Builder(
          builder: (innerContext) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): onFieldSubmitted,
              const SingleActivator(LogicalKeyboardKey.numpadEnter):
                  onFieldSubmitted,
              const SingleActivator(LogicalKeyboardKey.escape): () {
                Actions.maybeInvoke<DismissIntent>(innerContext, const DismissIntent());
              },
            },
            child: widget.fieldBuilder(context, controller, focusNode),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final entries = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 420),
              child: ListView.builder(
                key: ReferenceAutocompleteField.optionsListKey,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final suggestion = entries[index];
                  final secondaryLine = suggestion.kind == ReferenceKind.nodeOutput
                      ? (suggestion.nodeDisplayName ?? suggestion.nodeId!)
                      : 'pipeline variable';
                  return ListTile(
                    key: ReferenceAutocompleteField.optionKey(
                      suggestion.display,
                    ),
                    dense: true,
                    title: Text(suggestion.display),
                    subtitle: Text(
                      secondaryLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => onSelected(suggestion),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
