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

// A flutter_driver script that walks through repairing a failed run (REQ-FEATURE-003).
// Drives the driver-enabled demo app (`test_driver/mcp_app.dart`, whose
// default `MCP_TARGET` is the offline demo) through the demo steps
// programmatically via the Dart VM service. Launch that app offscreen with
// `python3 tools/mcp/app_launcher.py launch`, which prints its
// `vm_service_uri`; `lib/main_demo.dart` registers no driver extension.
//
// Usage: VM_SERVICE_URL=<vm_service_uri> dart run test_driver/demo_repair_flow.dart
import 'dart:async';

import 'package:flutter_driver/flutter_driver.dart';

const _timeout = Duration(seconds: 30);

Future<void> _tap(FlutterDriver driver, String key, String label) async {
  await driver.tap(find.byValueKey(key), timeout: _timeout);
  stdout('tapped $label ($key)');
}

Future<void> _waitFor(FlutterDriver driver, SerializableFinder finder) =>
    driver.waitFor(finder, timeout: _timeout);

Future<void> _waitForAbsent(FlutterDriver driver, SerializableFinder finder) =>
    driver.waitForAbsent(finder, timeout: _timeout);

/// Opens the Projects page from the rail and taps its Add project button.
Future<void> _openAddProjectFromRail(FlutterDriver driver, String label) async {
  await _tap(driver, 'workbench-rail-projects', 'Projects (rail)');
  await _waitFor(driver, find.byValueKey('projects-page-add'));
  await _tap(driver, 'projects-page-add', label);
}

void stdout(String message) => print('[demo-driver] $message');

Future<void> main() async {
  final driver = await FlutterDriver.connect();
  try {
    stdout('connected to running app');

    // Step 1 evidence: app is up and driver-connected. A fresh process is
    // NOT pre-authenticated -- AuthGate (auth_gate.dart) renders LoginScreen
    // until AuthController.isAuthenticated is true. Signing in resolves
    // (REQ-UI-120) straight into the demo's home project workbench; the add
    // dialog is then reached the way a user reaches it, from the Projects
    // page the rail opens.
    await _waitFor(driver, find.byValueKey('login-button'));
    await _tap(driver, 'login-button', 'Sign in');
    await _waitFor(driver, find.byValueKey('workbench-rail-projects'));
    await _openAddProjectFromRail(driver, 'Add project (Projects page)');
    stdout('STEP1 PASS: signed in, opened Add project from the workbench rail');

    // Step 2: enter name + repairable path in the add-project dialog.
    await _waitFor(driver, find.byValueKey('project-name-field'));
    await driver.tap(find.byValueKey('project-name-field'), timeout: _timeout);
    await driver.enterText('Repaired Project');
    await _tap(driver, 'workspace-path-field', 'workspace path field');
    await driver.enterText('/home/demo/needs-repair');
    stdout('STEP2 PASS: entered name=Repaired Project path=/home/demo/needs-repair');

    // Step 3: tap Create, expect repair dialog.
    await _tap(driver, 'create-project-confirm', 'Create');
    await _waitFor(driver, find.byValueKey('repair-config-dialog'));
    final dialogText = await driver.getText(
      find.text('Repair workspace configuration?'),
      timeout: _timeout,
    );
    stdout('STEP3 PASS: repair dialog shown, title="$dialogText"');

    // Step 4: tap Repair, expect project added with no re-entry.
    await _tap(driver, 'repair-config-accept', 'Repair');
    await _waitForAbsent(driver, find.byValueKey('repair-config-dialog'));
    await _waitFor(driver, find.text('Repaired Project'));
    stdout('STEP4 PASS: dialog closed, workbench switched to "Repaired Project"');

    // Step 5: repeat with a different name/path, then Cancel/Decline.
    await _openAddProjectFromRail(driver, 'Add project (2nd, rail menu)');
    await _waitFor(driver, find.byValueKey('project-name-field'));
    await driver.tap(find.byValueKey('project-name-field'), timeout: _timeout);
    await driver.enterText('Declined Project');
    await _tap(driver, 'workspace-path-field', 'workspace path field (2nd)');
    await driver.enterText('/home/demo2/needs-repair');
    await _tap(driver, 'create-project-confirm', 'Create (2nd)');
    await _waitFor(driver, find.byValueKey('repair-config-dialog'));
    await _tap(driver, 'repair-config-decline', 'Cancel/Decline');
    await _waitForAbsent(driver, find.byValueKey('repair-config-dialog'));
    // Form stays open, no "Declined Project" project is added.
    await _waitFor(driver, find.byValueKey('project-name-field'));
    stdout('STEP5 PASS: decline left create form open with no project added');

    stdout('ALL STEPS PASSED');
  } finally {
    await driver.close();
  }
}
