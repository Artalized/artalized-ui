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

import 'package:artalized_ui/src/config/public_api_version.dart';
import 'package:artalized_ui/src/discovery/dev_json_discovery.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_controller.dart';
import 'package:artalized_ui/src/endpoints/endpoint_list_store.dart';
import 'package:artalized_ui/src/endpoints/endpoint_probe.dart';
import 'package:artalized_ui/src/endpoints/server_endpoint.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late InMemoryEndpointListStore store;

  EndpointListController build({http.Client? client}) => EndpointListController(
    store: store,
    probe: EndpointProbe(
      client: client ?? MockClient((_) async => http.Response('', 500)),
    ),
  );

  setUp(() => store = InMemoryEndpointListStore());

  test(
    'empty store seeds one active endpoint from the migration url',
    () async {
      final controller = build();
      await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
      expect(controller.endpoints, hasLength(1));
      expect(controller.active!.url, 'http://localhost:8765');
      expect(controller.active!.name, 'localhost:8765');
    },
  );

  test('an active server that answers again allows run actions', () async {
    var answers = false;
    var probes = 0;
    final controller = build(
      client: MockClient((_) async {
        probes++;
        return answers
            ? http.Response(
                jsonEncode({
                  'service': 'artalized',
                  'public_api_major': kClientPublicApiMajor,
                }),
                200,
              )
            : http.Response('', 503);
      }),
    );
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    await controller.probe(controller.active!.id);
    expect(controller.activeAllowsRunActions, isFalse);

    answers = true;
    await controller.reprobeUnreachableActive();
    expect(controller.activeAllowsRunActions, isTrue);

    await controller.reprobeUnreachableActive();
    expect(probes, 2, reason: 'a reachable server is not probed again');
  });

  test('state survives a restart on the same store', () async {
    final first = build();
    await first.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    final added = await first.add(
      url: 'https://prod.example.com',
      name: ' Prod ',
    );
    await first.select(added.endpoint!.id);
    await first.rename(added.endpoint!.id, 'Production');
    await first.recolour(added.endpoint!.id, 0xFF123456);

    final second = build();
    await second.bootstrap(migrationSeedUrl: 'http://ignored:1');
    expect(second.endpoints, hasLength(2));
    expect(second.active!.name, 'Production');
    expect(second.active!.colorValue, 0xFF123456);
  });

  test('missing active id falls back to the first entry', () async {
    final seeded = build();
    await seeded.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    await store.save(
      EndpointListSnapshot(activeId: 'gone', endpoints: seeded.endpoints),
    );
    final controller = build();
    await controller.bootstrap(migrationSeedUrl: 'http://x:1');
    expect(controller.active, seeded.endpoints.first);
  });

  test(
    'duplicate url and insecure remote are refused, list unchanged',
    () async {
      final controller = build();
      await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
      final duplicate = await controller.add(url: 'http://localhost:8765/');
      final insecure = await controller.add(url: 'http://10.0.0.5:8765');
      final acknowledged = await controller.add(
        url: 'http://10.0.0.5:8765',
        insecureAcknowledged: true,
      );
      final invalid = await controller.add(url: 'ftp://nope');
      expect(duplicate.isOk, isFalse);
      expect(insecure.isOk, isFalse);
      expect(invalid.isOk, isFalse);
      expect(acknowledged.isOk, isTrue);
      expect(controller.endpoints, hasLength(2));
    },
  );

  test('names are trimmed and must be non-empty', () async {
    final controller = build();
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    final id = controller.active!.id;
    expect((await controller.rename(id, '   ')).isOk, isFalse);
    await controller.rename(id, '  Dev  ');
    expect(controller.active!.name, 'Dev');
  });

  test(
    'removing the active endpoint activates the first; last is refused',
    () async {
      final controller = build();
      await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
      final other = await controller.add(url: 'https://b.example.com');
      await controller.select(other.endpoint!.id);
      await controller.remove(other.endpoint!.id);
      expect(controller.active!.url, 'http://localhost:8765');
      expect((await controller.remove(controller.active!.id)).isOk, isFalse);
      expect(controller.endpoints, hasLength(1));
    },
  );

  test('stored json carries no token or session data', () async {
    final controller = build();
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    final stored = jsonEncode((await store.load())!.toJson());
    expect(stored.contains('token'), isFalse);
    expect(stored.contains('session'), isFalse);
  });

  test('probe cache gates run actions', () async {
    final controller = build(
      client: MockClient(
        (request) async => request.url.host == 'down'
            ? http.Response('', 500)
            : http.Response(
                jsonEncode({
                  'service': 'artalized',
                  'public_api_version': '1.0',
                  'public_api_major': 1,
                }),
                200,
              ),
      ),
    );
    await controller.bootstrap(migrationSeedUrl: 'http://localhost:8765');
    expect(controller.activeAllowsRunActions, isTrue);
    final down = await controller.add(url: 'https://down');
    await controller.probeAll();
    expect(controller.probeResults, hasLength(2));
    await controller.select(down.endpoint!.id);
    expect(controller.activeAllowsRunActions, isFalse);
  });

  group('managed live local entry (TC-012)', () {
    ResolvedServerEndpoint found(
      int port, {
      String source = '/w/.artalized/dev.json',
    }) => ResolvedServerEndpoint(url: 'http://127.0.0.1:$port', source: source);

    Future<EndpointListController> seeded() async {
      final controller = build();
      await controller.bootstrap(migrationSeedUrl: 'https://prod.example.com');
      return controller;
    }

    test(
      'creates one managed entry; the same address changes nothing',
      () async {
        final controller = await seeded();
        await controller.reconcileDiscovered(found(9001));
        final managed = controller.endpoints.where((e) => e.isManaged).toList();
        expect(managed, hasLength(1));
        expect(managed.single.id, kManagedEndpointId);
        expect(managed.single.url, 'http://127.0.0.1:9001');
        expect(managed.single.discoverySource, '/w/.artalized/dev.json');
        var notified = 0;
        controller.addListener(() => notified++);
        await controller.reconcileDiscovered(found(9001));
        expect(controller.endpoints, hasLength(2));
        expect(notified, 0);
      },
    );

    test('a new port rewrites in place; null removes the entry', () async {
      final controller = await seeded();
      await controller.reconcileDiscovered(found(9001));
      final before = controller.endpoints.last;
      await controller.rename(before.id, 'Laptop');
      await controller.reconcileDiscovered(
        found(9002, source: 'registered service'),
      );
      final after = controller.endpoints.last;
      expect(after.id, before.id);
      expect(after.name, 'Laptop');
      expect(after.colorValue, before.colorValue);
      expect(after.url, 'http://127.0.0.1:9002');
      expect(after.discoverySource, 'registered service');
      await controller.reconcileDiscovered(null);
      expect(controller.endpoints.where((e) => e.isManaged), isEmpty);
    });

    test(
      'user entries are never rewritten and no duplicate row appears',
      () async {
        final controller = await seeded();
        final other = (await controller.add(
          url: 'http://10.0.0.7:8765',
          insecureAcknowledged: true,
        )).endpoint!;
        final mine = (await controller.add(
          url: 'http://127.0.0.1:9001',
        )).endpoint!;
        await controller.reconcileDiscovered(found(9001));
        expect(controller.endpoints.where((e) => e.isManaged), isEmpty);
        await controller.reconcileDiscovered(found(9003));
        expect(controller.endpoints.firstWhere((e) => e.id == other.id), other);
        expect(controller.endpoints.firstWhere((e) => e.id == mine.id), mine);
      },
    );

    test(
      'editing the url detaches; rename and recolour keep it managed',
      () async {
        final controller = await seeded();
        await controller.reconcileDiscovered(found(9001));
        await controller.rename(kManagedEndpointId, 'Local');
        await controller.recolour(kManagedEndpointId, 0xFF123456);
        expect(controller.endpoints.last.isManaged, isTrue);
        expect(controller.endpoints.last.sessionKey, kManagedEndpointId);
        await controller.updateUrl(kManagedEndpointId, 'http://127.0.0.1:9100');
        final detached = controller.endpoints.last;
        expect(detached.sessionKey, isNot(kManagedEndpointId));
        expect(detached.isManaged, isFalse);
        expect(detached.discoverySource, isNull);
        await controller.reconcileDiscovered(found(9002));
        expect(
          controller.endpoints.firstWhere((e) => e.id == detached.id),
          detached,
        );
        final fresh = controller.endpoints.where((e) => e.isManaged).single;
        expect(fresh.id, isNot(detached.id));
        expect(fresh.url, 'http://127.0.0.1:9002');
      },
    );

    test(
      'a managed entry that is the only one is kept when discovery is empty',
      () async {
        final controller = build();
        await controller.bootstrap(
          migrationSeedUrl: 'http://127.0.0.1:9001',
          discoveredSeed: found(9001),
        );
        await controller.reconcileDiscovered(null);
        expect(controller.endpoints, hasLength(1));
      },
    );

    test(
      'a discovery seed becomes the managed entry, an override stays ordinary',
      () async {
        final fromDiscovery = build();
        await fromDiscovery.bootstrap(
          migrationSeedUrl: 'http://127.0.0.1:9001',
          discoveredSeed: found(9001),
        );
        expect(fromDiscovery.active!.isManaged, isTrue);
        store = InMemoryEndpointListStore();
        final fromOverride = build();
        await fromOverride.bootstrap(
          migrationSeedUrl: 'http://override:1',
          discoveredSeed: const ResolvedServerEndpoint(
            url: 'http://override:1',
            source: kExplicitOverrideSource,
          ),
        );
        expect(fromOverride.active!.isManaged, isFalse);
      },
    );

    test(
      'the managed entry survives a restart with its id and source',
      () async {
        final first = await seeded();
        await first.reconcileDiscovered(found(9001));
        final second = build();
        await second.bootstrap(migrationSeedUrl: 'http://ignored:1');
        expect(second.endpoints.last.id, kManagedEndpointId);
        expect(second.endpoints.last.discoverySource, '/w/.artalized/dev.json');
      },
    );
  });
}
