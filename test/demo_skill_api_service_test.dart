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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const workspace = '/ws';

  test('reads a sample skill with markdown features', () async {
    final service = DemoSkillApiService();
    final document = await service.readSkill(workspace, 'analyse');
    expect(document.readOnly, isFalse);
    expect(document.content, contains('## Guidelines'));
    expect(document.content, contains('```json'));
    expect(document.content, contains('| Verdict'));
    expect(document.contentHash, startsWith('sha256:'));
  });

  test('saving with the current hash updates content and hash', () async {
    final service = DemoSkillApiService();
    final document = await service.readSkill(workspace, 'analyse');
    final result = await service.writeSkill(workspace, 'analyse', '# New',
        expectedHash: document.contentHash);
    expect(result, isA<SkillSaveOk>());
    final reread = await service.readSkill(workspace, 'analyse');
    expect(reread.content, '# New');
    expect((result as SkillSaveOk).contentHash, reread.contentHash);
  });

  test('a stale hash conflicts and leaves content untouched', () async {
    final service = DemoSkillApiService();
    final document = await service.readSkill(workspace, 'analyse');
    service.simulateExternalChange('analyse', '# Elsewhere');
    final result = await service.writeSkill(workspace, 'analyse', '# Mine',
        expectedHash: document.contentHash);
    expect(result, isA<SkillSaveConflict>());
    expect((await service.readSkill(workspace, 'analyse')).content,
        '# Elsewhere');
  });

  test('a null hash overwrites', () async {
    final service = DemoSkillApiService();
    service.simulateExternalChange('analyse', '# Elsewhere');
    final result = await service.writeSkill(workspace, 'analyse', '# Mine');
    expect(result, isA<SkillSaveOk>());
    expect((await service.readSkill(workspace, 'analyse')).content, '# Mine');
  });

  group('bound contracts (REQ-UI-117)', () {
    const binding = SkillBinding(pipelineId: 'pl-1');
    const contract = 'acme-breakdown.check_ready';

    test('a bound workflow.node contract opens the nested pack skill read-only',
        () async {
      final service = DemoSkillApiService();
      final document =
          await service.readSkill(workspace, contract, binding: binding);
      expect(document.skillRef, contract);
      expect(document.readOnly, isTrue);
      expect(document.readOnlyReason, contains('Copy the node into'));
      expect(
          document.path,
          'platform:acme/nodes/acme-breakdown/'
          'check_ready/context.md');
      final result = await service.writeSkill(workspace, contract, 'x',
          binding: binding);
      expect((result as SkillSaveRefused).code, 'read_only');
    });

    test('the same contract without a binding stays a bare workspace skill',
        () async {
      final service = DemoSkillApiService();
      final document = await service.readSkill(workspace, contract);
      expect(document.readOnly, isFalse);
      expect(document.path,
          '.artalized/nodes/$contract/context.md');
    });

    test('a bound contract with no workflow.node shape is a bare workspace skill',
        () async {
      final service = DemoSkillApiService();
      final document =
          await service.readSkill(workspace, 'analyse', binding: binding);
      expect(document.readOnly, isFalse);
      expect(document.path, '.artalized/nodes/analyse/context.md');
    });

    test('a bound pack the platform does not ship is editable and round-trips',
        () async {
      final service = DemoSkillApiService(boundPack: 'my-pack');
      final read =
          await service.readSkill(workspace, contract, binding: binding);
      expect(read.readOnly, isFalse);
      final saved = await service.writeSkill(workspace, contract, '# Mine',
          expectedHash: read.contentHash, binding: binding);
      expect(saved, isA<SkillSaveOk>());
      final reread =
          await service.readSkill(workspace, contract, binding: binding);
      expect(reread.content, '# Mine');
      expect((saved as SkillSaveOk).contentHash, reread.contentHash);
    });

    test('a missing bound contract is not found, naming contract and profile',
        () async {
      final service = DemoSkillApiService(missingContracts: {'flow.ghost'});
      await expectLater(
        service.readSkill(workspace, 'flow.ghost',
            binding: const SkillBinding(
                pipelineId: 'pl-1', bindingProfile: 'staging')),
        throwsA(isA<SkillReadException>()
            .having((e) => e.code, 'code', 'not_found')
            .having((e) => e.message, 'message',
                allOf(contains('flow.ghost'), contains("'staging'")))),
      );
    });
  });

  group('node run requests (REQ-BUG-031)', () {
    const binding = SkillBinding.nodeRun(runId: 'r1', nodeRunId: 'nr1');
    const contract = 'acme-breakdown-create.triage';

    test('a node run resolves a generated pack skill read-only, by absolute path',
        () async {
      final service = DemoSkillApiService();
      final document =
          await service.readSkill(workspace, contract, binding: binding);
      expect(document.readOnly, isTrue);
      expect(document.readOnlyReason, contains('generated pack'));
      expect(document.path, startsWith('${DemoSkillApiService.demoConfigRoot}/'));
      expect(document.path, endsWith('/acme-breakdown-create/triage/context.md'));
      final result =
          await service.writeSkill(workspace, contract, 'x', binding: binding);
      expect((result as SkillSaveRefused).code, 'read_only');
    });

    test('a missing contract names the node run and the profile', () async {
      final service = DemoSkillApiService(missingContracts: {contract});
      await expectLater(
        service.readSkill(workspace, contract, binding: binding),
        throwsA(isA<SkillReadException>().having(
            (e) => e.message,
            'message',
            allOf(contains(contract), contains("'nr1'"), contains("'default'")))),
      );
    });
  });

  test('a first-party ref is read-only and refuses saves', () async {
    final service = DemoSkillApiService();
    final document = await service.readSkill(workspace, 'reference:judge');
    expect(document.readOnly, isTrue);
    expect(document.readOnlyReason, contains('ships with the platform'));
    final result = await service.writeSkill(workspace, 'reference:judge', 'x');
    expect(result, isA<SkillSaveRefused>());
    expect((result as SkillSaveRefused).code, 'read_only');
  });
}
