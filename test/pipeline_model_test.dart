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

import 'package:artalized_ui/src/models/pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Pipeline.fromJson', () {
    test('parses required fields', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': '.artalized/pipelines/development.yaml',
        'status': 'registered',
      });

      expect(pipeline.id, 'pipe-1');
      expect(pipeline.pipelineConfig, '.artalized/pipelines/development.yaml');
      expect(pipeline.status, 'registered');
    });

    test('parses user_invocable when true', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'user_invocable': true,
      });

      expect(pipeline.userInvocable, isTrue);
    });

    test('parses user_invocable when false', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'user_invocable': false,
      });

      expect(pipeline.userInvocable, isFalse);
    });

    test('defaults user_invocable to true when absent', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
      });

      expect(pipeline.userInvocable, isTrue);
    });

    test('defaults user_invocable to true on non-bool payload', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'user_invocable': 'yes',
      });

      expect(pipeline.userInvocable, isTrue);
    });

    test('parses pack when present', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'pack': 'artalized/demo',
      });

      expect(pipeline.pack, 'artalized/demo');
    });

    test('defaults pack to null when absent', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
      });

      expect(pipeline.pack, isNull);
    });

    test('defaults pack to null on non-string payload', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'pipe-1',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'pack': 42,
      });

      expect(pipeline.pack, isNull);
    });
  });

  group('Pipeline.packLabel', () {
    test('returns segment after slash', () {
      const pipeline = Pipeline(
        id: 'p',
        pipelineConfig: 'a.yaml',
        status: 'registered',
        pack: 'artalized/demo',
      );
      expect(pipeline.packLabel, 'demo');
    });

    test('returns null when pack is null', () {
      const pipeline = Pipeline(
        id: 'p',
        pipelineConfig: 'a.yaml',
        status: 'registered',
      );
      expect(pipeline.packLabel, isNull);
    });

    test('returns full value when no slash present', () {
      const pipeline = Pipeline(
        id: 'p',
        pipelineConfig: 'a.yaml',
        status: 'registered',
        pack: 'standalone',
      );
      expect(pipeline.packLabel, 'standalone');
    });
  });

  group('Pipeline.name', () {
    test('strips directory and extension from pipeline_config', () {
      final pipeline = Pipeline(
        id: 'pipe-1',
        pipelineConfig: '.artalized/pipelines/development.yaml',
        status: 'registered',
      );
      expect(pipeline.name, 'development');
    });

    test('returns filename when no extension', () {
      final pipeline = Pipeline(
        id: 'pipe-1',
        pipelineConfig: 'pipelines/legacy',
        status: 'registered',
      );
      expect(pipeline.name, 'legacy');
    });
  });

  group('Pipeline.nodeHistoryIdentity', () {
    // REQ-SERVER-039: the engine writes the bare pack directory name into
    // node_runs.node_identity (compute_node_identity + pack_of_pipeline_path).
    test('uses the bare pack name for a namespaced pack', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'p',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
        'pack': 'artalized/demo',
      });

      expect(pipeline.nodeHistoryIdentity('flow', 'n1'), 'demo:flow/n1');
    });

    test('uses workspace for a pack-less pipeline', () {
      final pipeline = Pipeline.fromJson(<String, dynamic>{
        'id': 'p',
        'pipeline_config': 'a.yaml',
        'status': 'registered',
      });

      expect(pipeline.nodeHistoryIdentity('flow', 'n1'), 'workspace:flow/n1');
    });
  });
}
