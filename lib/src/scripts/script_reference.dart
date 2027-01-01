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

/// Whether a node's `script:` value can name a file the server may open.
///
/// The engine resolves the whole value as one address, so a value with
/// whitespace, a newline or shell syntax is an inline body that runs as-is and
/// has no file to open (REQ-UI-118). A single bare word such as `date` still
/// passes: whether it names a file is only known to the server, which answers
/// not found, and the viewer shows that message.
bool isScriptFileReference(String? script) {
  final value = script?.trim() ?? '';
  return value.isNotEmpty && !_inlineBodyPattern.hasMatch(value);
}

final RegExp _inlineBodyPattern = RegExp(r'[\s;|&<>$`()"\x27{}*?!]');
