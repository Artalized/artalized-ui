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

import 'dart:convert';

import 'package:artalized_ui/src/models/invocation_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('InvocationContext', () {
    test('parses the full contract from a decoded map', () {
      final context = InvocationContext.fromJson(<String, dynamic>{
        'schema_version': 1,
        'cwd': '/w/.worktrees/feat',
        'branch': 'feat',
        'worktree': '/w/.worktrees/feat',
        'repo_root': '/w',
        'exec_cwd': '/w/.worktrees/feat',
      });

      expect(context.schemaVersion, 1);
      expect(context.cwd, '/w/.worktrees/feat');
      expect(context.branch, 'feat');
      expect(context.worktree, '/w/.worktrees/feat');
      expect(context.repoRoot, '/w');
      expect(context.execCwd, '/w/.worktrees/feat');
    });

    test('round-trips through a persisted JSON string', () {
      const original = InvocationContext(
        cwd: '/w',
        branch: 'main',
        worktree: '/w',
        repoRoot: '/w',
        execCwd: '/w',
      );

      final parsed = InvocationContext.tryParse(jsonEncode(original.toJson()));

      expect(parsed, original);
    });

    test('tryParse treats absent/blank/invalid values as no context', () {
      expect(InvocationContext.tryParse(null), isNull);
      expect(InvocationContext.tryParse(''), isNull);
      expect(InvocationContext.tryParse('   '), isNull);
      expect(InvocationContext.tryParse('not json'), isNull);
      // A JSON scalar is not a valid contract object.
      expect(InvocationContext.tryParse('42'), isNull);
    });

    test('ignores unknown fields and tolerates missing optionals', () {
      final context = InvocationContext.fromJson(<String, dynamic>{
        'cwd': '/w',
        'future_field': 'ignored',
      });

      expect(context.cwd, '/w');
      expect(context.branch, isNull);
      expect(context.execCwd, isNull);
      expect(context.schemaVersion, InvocationContext.currentSchemaVersion);
    });

    test('defaults schema version to the current contract version', () {
      const context = InvocationContext(cwd: '/w');
      expect(context.schemaVersion, InvocationContext.currentSchemaVersion);
    });
  });
}
