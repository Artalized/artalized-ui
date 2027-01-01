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

/// A script as the server resolves it for a node: the file the node runs
/// (or, for an agent node, the prompt file it sends).
class ScriptDocument {
  const ScriptDocument({
    required this.scriptRef,
    required this.content,
    required this.path,
    this.pack,
  });

  final String scriptRef;
  final String content;

  /// Workspace-relative path, or `<pack>:<path>` for a file outside the
  /// workspace; never a host path.
  final String path;

  /// The pack the reference resolved through, or null for a workspace script.
  final String? pack;
}

class ScriptReadException implements Exception {
  const ScriptReadException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Read-only access to a script node's script (REQ-UI-118). There is
/// deliberately no write counterpart: editing a script that runs in the
/// sandbox is a separate trust question.
abstract class ScriptApiService {
  Future<ScriptDocument> readScript(String workspace, String scriptRef);
}

ScriptApiService? maybeScriptApiService(BuildContext context) {
  try {
    return Provider.of<ScriptApiService>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}
