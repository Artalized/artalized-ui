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

// REQ-UI-117: the offline demo serves the generated acme-breakdown
// pipeline, and its node's contract opens the first-party nested skill.

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the demo lists the acme-breakdown pipeline with its profile',
      () async {
    final pipelines = await DemoPipelineApiService().listPipelines('demo-project');
    final breakdown = pipelines.singleWhere((p) => p.id == 'demo-acme-breakdown');
    expect(breakdown.declaredBindingProfile, 'mock');
    expect(breakdown.pack, 'artalized/acme');
  });

  test('its editor yaml declares the bound agent node and the demo skill opens',
      () async {
    final editor = DemoPipelineEditorApiService();
    final read = await editor.readPipeline(
        '/ws', 'acme:pipelines/acme-breakdown.yaml');
    expect(read.yaml, contains('contract: acme-breakdown.check_ready'));

    final document = await DemoSkillApiService().readSkill(
      '/ws',
      'acme-breakdown.check_ready',
      binding: const SkillBinding(pipelineId: 'demo-acme-breakdown'),
    );
    expect(document.readOnly, isTrue);
    expect(
        document.path,
        'platform:acme/nodes/acme-breakdown/'
        'check_ready/context.md');
  });
}
