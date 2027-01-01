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

import '../app.dart';
import '../config/app_version_info.dart';
import '../endpoints/endpoint_list_store.dart';
import 'demo_connection_simulator.dart';
import 'demo_qr_scanner.dart';
import 'demo_fix_helper_api_service.dart';
import 'demo_run_fix_api_service.dart';
import 'demo_endpoints.dart';
import 'demo_people.dart';
import 'demo_services.dart';
import 'demo_script_api_service.dart';
import 'demo_skill_api_service.dart';
import 'demo_updates.dart';

/// Builds the offline demo variant of [ArtalizedApp]: every API surface is
/// backed by an in-memory fake from `ui/lib/src/demo/`, so the full UI — the
/// projects list, the project overview page, the unified launcher form
/// (REQ-UI-034), and the monitor screen — is exercisable without a live
/// server (REQ-UI-034 AC-008).
///
/// Launched by `ui/lib/main_demo.dart`:
///
/// ```sh
/// cd ui && flutter run -d linux -t lib/main_demo.dart
/// ```
///
/// This is the server-free counterpart to `demo/launch.sh` (which boots a live
/// mock server). It is the demo path the REQ-UI-034 launcher walkthrough
/// targets, because the launcher descriptors are served by
/// [DemoPipelineLauncherApiService] rather than depending on a registered
/// pipeline declaring `inputs:` against a running server.
///
/// [signInDelay] holds the demo sign-in pending so the login screen's
/// in-progress state (REQ-BUG-014) is visible; `lib/main_demo.dart` passes
/// `DemoAuthClient.visibleSignInDelay`, harnesses keep the instant default.
///
/// [appVersionInfo] defaults to the platform lookup, exactly as the real
/// client does, so the demo shows the same version and beta label
/// (REQ-PLATFORM-066); a test host with no platform channel passes one in.
ArtalizedApp buildDemoApp({
  AppVersionInfo? appVersionInfo,
  Duration signInDelay = Duration.zero,
}) {
  final versionInfo = appVersionInfo ?? AppVersionInfo();
  final clientManifestSource = DemoClientManifestSource(versionInfo);
  final demoHttpClient = DemoHttpClient();
  final activeEndpoint = DemoActiveEndpoint();
  final localDiscovery = DemoLocalDiscovery();
  final sessionStores = DemoEndpointSessionStores(activeEndpoint);
  // REQ-UI-104: the fix helper applies an approved fix into the same files the
  // editor serves, so the editor's re-check sees the real outcome.
  final editorService = DemoPipelineEditorApiService();
  final peopleService = DemoPeopleApiService();
  return ArtalizedApp(
    authClient: DemoAuthClient(signInDelay: signInDelay),
    httpClient: demoHttpClient,
    connectionFailureSimulator: DemoConnectionSimulator(
      demoHttpClient,
      onFailureStarted: localDiscovery.restart,
    ),
    // REQ-UI-108 AC-011: the laptop row follows the scripted discovery.
    discoverServer: localDiscovery.discover,
    // REQ-UI-108: three saved demo endpoints, each with its own projects,
    // an in-memory session store and a scripted probe result.
    initialEndpoints: demoEndpoints(),
    endpointListStore: InMemoryEndpointListStore(),
    endpointProbe: DemoEndpointProbe(),
    sessionStoreFactory: sessionStores.forEndpoint,
    projectApiService: DemoProjectApiService(activeEndpoint: activeEndpoint),
    pipelineApiService: DemoPipelineApiService(),
    pipelineLauncherApiService: DemoPipelineLauncherApiService(),
    editorApiService: editorService,
    skillApiService: DemoSkillApiService(),
    scriptApiService: DemoScriptApiService(),
    fixHelperApiService:
        DemoFixHelperApiService(files: editorService.workspaceFiles),
    runFixApiService: DemoRunFixApiService(),
    monitorServiceFactory: (_, _) => DemoPipelineMonitorApiService(),
    pipelineOverviewApiServiceFactory: () => DemoPipelineOverviewApiService(),
    runningPipelinesApiServiceFactory: () => DemoRunningPipelinesApiService(),
    packsApiServiceFactory: () => DemoPacksApiService(),
    peopleApiServiceFactory: () => peopleService,
    accountRequestFeedFactory: () => DemoAccountRequestFeed(peopleService),
    incidentsApiServiceFactory: () => DemoIncidentsApiService(),
    // REQ-UI-094 AC-5: resumes straight into the demo project's workbench
    // (REQ-UI-120: launch never shows a Projects screen); REQ-UI-111 lands
    // it on the project overview page, the workbench's entry surface.
    lastActiveProjectPreferences: DemoLastActiveProjectPreferences(
      activeEndpoint: activeEndpoint,
    ),
    testRunnerApiService: DemoTestRunnerApiService(),
    editorLaunchServiceFactory: () => DemoEditorLaunchService(),
    appVersionInfo: versionInfo,
    // REQ-PLATFORM-081: every step of Check for updates, without a request.
    clientManifestSource: clientManifestSource,
    clientInstaller: DemoClientInstaller(clientManifestSource),
    serverUpdateApiService: DemoServerUpdateApiService(activeEndpoint),
    // REQ-UI-080: stands in for the camera so "Scan to connect" works offline.
    qrScanner: const DemoQrScanner(),
  );
}
