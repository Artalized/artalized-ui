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

import '../auth/secure_session_store.dart';
import '../config/public_api_version.dart';
import '../discovery/dev_json_discovery.dart';
import '../endpoints/endpoint_probe.dart';
import '../endpoints/server_endpoint.dart';
import '../models/project.dart';
import 'demo_services.dart';

/// Tracks which demo endpoint is active so the demo's fake services can serve
/// that endpoint's own data (REQ-UI-108). It is updated when the app asks for
/// the active endpoint's session store, which happens on every (re)bind and
/// before the project list reloads.
class DemoActiveEndpoint {
  /// The laptop is the managed live-local entry (REQ-UI-108 AC-011), so it
  /// carries the managed id.
  static const String laptopId = kManagedEndpointId;
  static const String teamId = 'demo-endpoint-team';
  static const String colleagueId = 'demo-endpoint-colleague';

  String id = laptopId;
}

/// The three saved demo endpoints. Hosts use reserved example names and
/// private addresses; nothing is ever contacted.
List<ServerEndpoint> demoEndpoints() => <ServerEndpoint>[
      ServerEndpoint(
        id: DemoActiveEndpoint.laptopId,
        url: 'http://localhost:8765',
        name: 'Laptop (local)',
        colorValue: kEndpointPalette[0],
        discoverySource: DemoLocalDiscovery.scenarios.first.source,
      ),
      ServerEndpoint(
        id: DemoActiveEndpoint.teamId,
        url: 'https://team.artalized.example',
        name: 'Team server',
        colorValue: kEndpointPalette[3],
      ),
      ServerEndpoint(
        id: DemoActiveEndpoint.colleagueId,
        url: 'http://192.168.1.20:8765',
        name: 'Colleague (HTTP)',
        colorValue: kEndpointPalette[5],
        insecureAcknowledged: true,
      ),
    ];

/// Scripted discovery behind the demo's managed laptop entry (REQ-UI-108
/// AC-011 to AC-013). Each simulated connection failure (the command-palette
/// "simulate connection failure" action) stands for the local server
/// restarting: the next scenario becomes what discovery reports, so the
/// laptop row follows a new port and names the source that answered:
/// the workspace `dev.json`, then the registered service after a refusing
/// `dev.json`, then the pinned `config.toml` address.
class DemoLocalDiscovery {
  static const List<ResolvedServerEndpoint> scenarios =
      <ResolvedServerEndpoint>[
        ResolvedServerEndpoint(
          url: 'http://localhost:8765',
          source: '/demo/workspace/.artalized/dev.json',
        ),
        ResolvedServerEndpoint(
          url: 'http://localhost:8766',
          source: 'registered service (~/.artalized/registered-service.json)',
        ),
        ResolvedServerEndpoint(
          url: 'http://localhost:8767',
          source: kPinnedServerSource,
        ),
      ];

  int _index = 0;

  ResolvedServerEndpoint get current => scenarios[_index];

  /// The local server restarted on another port.
  void restart() => _index = (_index + 1) % scenarios.length;

  Future<ResolvedServerEndpoint?> discover() async => current;
}

/// Project list served by one demo endpoint. The laptop keeps the seeded demo
/// projects, so a switch away from it visibly changes the data.
List<Project> demoProjectsForEndpoint(String endpointId) {
  final now = DateTime.now().toUtc().toIso8601String();
  Project project(String id, String name, String path) => Project(
        id: id,
        name: name,
        workspacePath: path,
        createdAt: now,
        updatedAt: now,
        status: 'idle',
        ownerId: 'demo-owner',
      );
  switch (endpointId) {
    case DemoActiveEndpoint.teamId:
      return <Project>[
        project('team-platform', 'Team Platform', '/srv/team/platform'),
        project('team-billing', 'Team Billing', '/srv/team/billing'),
      ];
    case DemoActiveEndpoint.colleagueId:
      return <Project>[
        project('colleague-spike', 'Colleague Spike', '/home/colleague/spike'),
      ];
    default:
      return demoSeedProjects();
  }
}

/// Probe answering from the demo's fixed table: the first two endpoints are
/// compatible, the colleague's server reports an unsupported API major.
class DemoEndpointProbe implements EndpointProbe {
  DemoEndpointProbe({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  @override
  Future<EndpointProbeResult> probe(String url) async {
    final incompatible = url.contains('192.168.1.20');
    return EndpointProbeResult(
      reachability: EndpointReachability.reachable,
      checkedAt: _clock(),
      publicApiMajor: incompatible ? 99 : kClientPublicApiMajor,
      publicApiVersion: incompatible ? '99.0' : '$kClientPublicApiMajor.0',
    );
  }

  @override
  Duration get timeout => const Duration(seconds: 2);
}

/// One in-memory session store per demo endpoint, created on demand. In
/// memory on purpose: the demo shares the real client's app id, so persisting
/// would leak demo tokens into the real client's secure storage.
class DemoEndpointSessionStores {
  DemoEndpointSessionStores(this.activeEndpoint);

  final DemoActiveEndpoint activeEndpoint;
  final Map<String, SecureSessionStore> _stores = {};

  SecureSessionStore forEndpoint(String sessionKey) {
    activeEndpoint.id = sessionKey.split('@').first;
    return _stores.putIfAbsent(sessionKey, _DemoSessionStore.new);
  }
}

class _DemoSessionStore implements SecureSessionStore {
  PersistedSession? _session;

  @override
  Future<PersistedSession?> read() async => _session;

  @override
  Future<void> write(PersistedSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
