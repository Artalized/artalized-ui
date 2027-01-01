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
import 'dart:io';

import 'dev_json_discovery.dart';

Future<ResolvedServerEndpoint?> platformDiscoverDevJson({
  String? startingDirectoryPath,
}) async {
  Directory dir = startingDirectoryPath != null
      ? Directory(startingDirectoryPath)
      : Directory.current;
  while (true) {
    final candidate = File(
      '${dir.path}${Platform.pathSeparator}.artalized${Platform.pathSeparator}dev.json',
    );
    if (await candidate.exists()) {
      try {
        final content = await candidate.readAsString();
        final json = jsonDecode(content) as Map<String, dynamic>;
        final port = json['port'];
        if (port is int) {
          return ResolvedServerEndpoint(
            url: 'http://127.0.0.1:$port',
            source: candidate.path,
            workspacePath: dir.path,
          );
        }
      } catch (_) {
        // Malformed dev.json — treat as absent and continue walking up.
      }
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      break;
    }
    dir = parent;
  }
  return null;
}

File? _registeredServiceRecord() {
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  if (home == null || home.isEmpty) {
    return null;
  }
  return File(
    '$home${Platform.pathSeparator}.artalized${Platform.pathSeparator}registered-service.json',
  );
}

Future<List<ResolvedServerEndpoint>> platformDiscoverRegisteredService({
  String? recordPath,
}) async {
  final record = recordPath != null
      ? File(recordPath)
      : _registeredServiceRecord();
  if (record == null) {
    return const <ResolvedServerEndpoint>[];
  }
  try {
    return parseRegisteredServiceCandidates(
      await record.readAsString(),
      source: record.path,
    );
  } catch (_) {
    return const <ResolvedServerEndpoint>[];
  }
}

Future<ResolvedServerEndpoint?> platformDiscoverPinnedServer() async {
  final record = _registeredServiceRecord();
  if (record == null) {
    return null;
  }
  try {
    return parsePinnedServerRecord(await record.readAsString());
  } catch (_) {
    return null;
  }
}
