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

import 'skill_api_service.dart';

enum SkillLoadState { loading, loaded, failed }

/// Owns the state of one open skill: the loaded document, the editable text,
/// the disk-content token used for conflict detection, and save/reload.
class SkillEditorController extends ChangeNotifier {
  SkillEditorController({
    required this.service,
    required this.workspace,
    required this.skillRef,
    this.binding,
  }) {
    textController.addListener(_onTextChanged);
  }

  final SkillApiService service;
  final String workspace;
  final String skillRef;
  final SkillBinding? binding;
  final TextEditingController textController = TextEditingController();

  SkillLoadState loadState = SkillLoadState.loading;
  String? loadError;
  SkillDocument? document;
  String _savedContent = '';
  String? _loadedHash;
  String? saveError;
  bool saving = false;
  bool _disposed = false;

  bool get readOnly => document?.readOnly ?? false;
  String? get readOnlyReason => document?.readOnlyReason;
  String get path => document?.path ?? '';
  bool get isDirty =>
      loadState == SkillLoadState.loaded &&
      textController.text != _savedContent;
  bool get canSave => isDirty && !readOnly && !saving;

  void _onTextChanged() => notifyListeners();

  void _adopt(SkillDocument loaded) {
    document = loaded;
    _savedContent = loaded.content;
    _loadedHash = loaded.contentHash;
    textController.text = loaded.content;
    saveError = null;
    loadError = null;
    loadState = SkillLoadState.loaded;
  }

  /// Reads the skill from the server, dropping any local edits.
  Future<void> reload() async {
    loadState = SkillLoadState.loading;
    notifyListeners();
    try {
      final loaded = await service.readSkill(
        workspace,
        skillRef,
        binding: binding,
      );
      if (_disposed) return;
      _adopt(loaded);
    } catch (error) {
      if (_disposed) return;
      loadError = error.toString();
      loadState = SkillLoadState.failed;
    }
    notifyListeners();
  }

  /// Saves the current text. With [overwrite] the disk-content token is not
  /// sent, so a changed file is replaced.
  Future<SkillSaveResult> save({bool overwrite = false}) async {
    saving = true;
    saveError = null;
    notifyListeners();
    final content = textController.text;
    SkillSaveResult result;
    try {
      result = await service.writeSkill(
        workspace,
        skillRef,
        content,
        expectedHash: overwrite ? null : _loadedHash,
        binding: binding,
      );
    } catch (error) {
      result = SkillSaveRefused('error', error.toString());
    }
    if (_disposed) return result;
    saving = false;
    switch (result) {
      case SkillSaveOk(:final contentHash):
        _savedContent = content;
        _loadedHash = contentHash;
      case SkillSaveRefused(:final message):
        saveError = message;
      case SkillSaveConflict():
        break;
    }
    notifyListeners();
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    textController.removeListener(_onTextChanged);
    textController.dispose();
    super.dispose();
  }
}
