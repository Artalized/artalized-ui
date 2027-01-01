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

// Integration tests for REQ-UI-043:
//   - regression guard: DemoPipelineEditorApiService must implement every
//     method declared on PipelineEditorApiService so that future interface
//     additions leave a compile-time failure rather than a silent build break
//   - demo-mode wiring equivalent to `demo/launch.sh` boots without error
//     and the auth gate renders

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'helpers/fake_auth_client.dart';
import 'helpers/fake_pipeline_api_service.dart';
import 'helpers/fake_project_api_service.dart';
import 'helpers/fake_running_pipelines_api_service.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('REQ-UI-043: demo-mode regression guard', () {
    testWidgets(
      'TC-004: demo-mode wiring boots and auth gate renders; '
      'DemoPipelineEditorApiService implements the full interface (AC-003)',
      (tester) async {
        // Assigning DemoPipelineEditorApiService to PipelineEditorApiService is
        // the compile-time regression guard: if a method is added to the
        // interface without a matching implementation in the demo fake, this
        // line fails to compile and surfaces the drift before it reaches CI.
        final PipelineEditorApiService editorService =
            DemoPipelineEditorApiService();

        await tester.pumpWidget(
          ArtalizedApp(
            authClient: FakeAuthClient(),
            initialServerUrl: 'http://127.0.0.1:1',
            projectApiService: FakeProjectApiService(),
            pipelineApiService: FakePipelineApiService(),
            runningPipelinesApiServiceFactory: () =>
                FakeRunningPipelinesApiService(),
            editorApiService: editorService,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LoginScreen), findsOneWidget,
            reason: 'auth gate must render the login screen on first boot');
      },
    );
  });
}
