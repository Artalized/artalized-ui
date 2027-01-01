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

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// REQ-UI-138 AC-3 / REQ-PIPELINE-109 AC-1: nothing but a plan view's approve
// button starts a paid deep audit or a paid patch. The property is negative,
// over the whole client, so this reads the source; `deep_audit_screen_test.dart`
// and `audit_patch_screen_test.dart` hold the buttons' own behaviour.

const _screen = 'lib/src/monitor/pipeline_audit/deep_audit_screen.dart';
const _patchScreen =
    'lib/src/monitor/pipeline_audit/audit_patch_plan_screen.dart';

/// Every `path: line` of the client that matches [pattern], comments left out.
List<String> _matches(Pattern pattern) => [
  for (final entity in Directory('lib').listSync(recursive: true))
    if (entity is File && entity.path.endsWith('.dart'))
      for (final line in entity.readAsLinesSync())
        if (line.split('//').first.contains(pattern))
          '${entity.path}: ${line.trim()}',
];

void main() {
  test('only the plan view calls the approval', () {
    expect(_matches(RegExp(r'\.approveDeepAudit\b')), [
      '$_screen: final approval = await widget.source.approveDeepAudit(',
    ]);
    expect(_matches(RegExp(r'\.approveAuditPatches\b')), [
      '$_patchScreen: final approved = await widget.source.approveAuditPatches(',
    ]);
  });

  test('only the approve button reaches that call', () {
    // `_approve` is private to the file, so only its own lines count.
    for (final screen in [_screen, _patchScreen]) {
      final uses = _matches(
        RegExp(r'\b_approve\b'),
      ).where((match) => match.startsWith(screen));
      expect(uses, [
        '$screen: Future<void> _approve() async {',
        '$screen: onApprove: () => unawaited(_approve()),',
      ]);
    }
  });

  test('only one place writes the approval to the wire', () {
    expect(_matches("'deep_audit.approve'"), hasLength(1));
    expect(_matches("'audit_patches.approve'"), hasLength(1));
  });

  test('no trigger carries an audit field', () {
    expect(_matches(RegExp(r"\['audit'\]\s*=")), isEmpty);
  });
}
