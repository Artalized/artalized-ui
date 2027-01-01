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

// REQ-UI-098 AC-004: one counting/boolean formatting helper pair, so call
// sites stop hand-rolling `'node(s)'` or interpolating a raw bool.

/// Formats a count with its singular/plural noun, e.g. `countLabel(1,
/// 'node')` -> `'1 node'`, `countLabel(2, 'node')` -> `'2 nodes'`,
/// `countLabel(0, 'node')` -> `'0 nodes'`. [plural] overrides the default
/// `'${singular}s'` for irregular nouns.
String countLabel(int count, String singular, [String? plural]) {
  final pluralForm = plural ?? '${singular}s';
  return count == 1 ? '$count $singular' : '$count $pluralForm';
}

/// Renders a boolean as the sentence-case word `Yes` or `No`.
String yesNo(bool value) => value ? 'Yes' : 'No';

/// Upper-cased text for a table column header or small-caps label that is
/// not a `SectionHeader`. The copy module is the one place besides
/// `SectionHeader` allowed to upper-case rendered text (REQ-UI-098 AC-003).
String columnHeaderLabel(String text) => text.toUpperCase();

/// [text] as the start of a sentence, for a reason a server sent in lower case.
String capitalized(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
