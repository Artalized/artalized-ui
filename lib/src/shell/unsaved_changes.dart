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
import 'package:provider/provider.dart';

import 'workbench_page.dart';
import 'workbench_page_controller.dart';

/// Keys of the question asked before a pipeline editor with unsaved changes is
/// left (REQ-UI-136, superseding the tab-close dialog of REQ-UI-048 AC-007).
abstract final class UnsavedChangesDialog {
  static const dialogKey = Key('unsaved-changes-dialog');
  static const stayKey = Key('unsaved-changes-stay');
  static const discardKey = Key('unsaved-changes-discard');
  static const saveKey = Key('unsaved-changes-save');
}

enum _Choice { stay, discard, save }

/// Asks to save, discard or stay on [page]. True when it may be left: a failed
/// save keeps the user on the editor, which shows why it failed. Dismissing the
/// dialog stays.
Future<bool> askAboutUnsavedChanges(
  BuildContext context,
  WorkbenchPageController pages,
  WorkbenchPage page,
) async {
  final choice = await showDialog<_Choice>(
    context: context,
    builder: (dialogContext) {
      void answer(_Choice choice) => Navigator.of(dialogContext).pop(choice);
      return AlertDialog(
        key: UnsavedChangesDialog.dialogKey,
        title: const Text('Save your changes?'),
        content: Text('"${page.title}" has unsaved changes.'),
        actions: [
          TextButton(
            key: UnsavedChangesDialog.stayKey,
            onPressed: () => answer(_Choice.stay),
            child: const Text('Stay'),
          ),
          TextButton(
            key: UnsavedChangesDialog.discardKey,
            onPressed: () => answer(_Choice.discard),
            child: const Text('Discard'),
          ),
          FilledButton(
            key: UnsavedChangesDialog.saveKey,
            onPressed: () => answer(_Choice.save),
            child: const Text('Save'),
          ),
        ],
      );
    },
  );
  return switch (choice) {
    _Choice.save => pages.requestSave(page.id),
    _Choice.discard => true,
    _Choice.stay || null => false,
  };
}

/// Whether the workbench around [context] may be replaced as a whole (server
/// switch, sign-out). True outside a workbench or with nothing unsaved.
Future<bool> confirmLeaveWorkbench(BuildContext context) async {
  if (!context.mounted) return true;
  final pages = context.read<WorkbenchPageController?>();
  return pages == null || await pages.confirmLeave();
}
