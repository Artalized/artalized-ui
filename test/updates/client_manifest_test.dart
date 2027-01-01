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

// REQ-PLATFORM-081 AC-001: the client trusts latest.json only with a valid
// signature under its built-in key.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:artalized_ui/src/updates/client_manifest_source.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Written by scripts/release_manifest.py and signed by
// scripts/release_signature.py with the test key of RFC 8032 section 7.1,
// TEST 2.
const _seedHex =
    '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb';
const _publicKey = 'PUAXw+hDiVqStwqnTRt+vJyYLM8uxJaMwM1V8Sr0Zgw=';

final _manifest =
    File('test/updates/fixtures/client_latest.json').readAsBytesSync();
final _signature =
    File('test/updates/fixtures/client_latest.json.sig').readAsBytesSync();

ClientManifestSource _source({
  List<int>? manifest,
  List<int>? signature,
  int manifestStatus = 200,
  int signatureStatus = 200,
  String? publicKey = _publicKey,
}) {
  final client = MockClient((request) async {
    final isSignature = request.url.path.endsWith('.sig');
    return isSignature
        ? http.Response.bytes(signature ?? _signature, signatureStatus)
        : http.Response.bytes(manifest ?? _manifest, manifestStatus);
  });
  return publicKey == null
      ? ClientManifestSource(client: client)
      : ClientManifestSource(client: client, publicKey: publicKey);
}

Future<List<int>> _sign(List<int> message) async {
  final seed = [
    for (var i = 0; i < _seedHex.length; i += 2)
      int.parse(_seedHex.substring(i, i + 2), radix: 16),
  ];
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final signature = await Ed25519().sign(message, keyPair: keyPair);
  return utf8.encode('${base64Encode(signature.bytes)}\n');
}

Matcher _failsWith(ClientManifestProblem problem) => throwsA(
  isA<ClientManifestException>().having((e) => e.problem, 'problem', problem),
);

void main() {
  test('a manifest signed by the release script is accepted', () async {
    final release = await _source().fetch();

    expect(release.version, '0.2.0');
    expect(release.build.toString(), '0.2.0+7');
    expect(release.publicApiMajor, 1);
    final asset = release.assetFor('linux')!;
    expect(asset.name, 'artalized_ui-0.2.0+7-linux-x64.tar.gz');
    expect(asset.url.host, 'artalized.com');
    expect(asset.sha256, hasLength(64));
    expect(release.assetFor('windows'), isNull);
    expect(release.assetFor(null), isNull);
  });

  test('both files are read from artalized.com', () async {
    final urls = <String>[];
    final source = ClientManifestSource(
      client: MockClient((request) async {
        urls.add('${request.url}');
        return http.Response('', 404);
      }),
    );

    await expectLater(source.fetch(), throwsA(isA<ClientManifestException>()));

    expect(urls, [
      'https://artalized.com/downloads/client/latest.json',
      'https://artalized.com/downloads/client/latest.json.sig',
    ]);
  });

  test('a manifest signed by another key than the built-in one is refused', () {
    expect(
      _source(publicKey: null).fetch(),
      _failsWith(ClientManifestProblem.wrongSignature),
    );
  });

  test('a manifest without a signature is refused', () {
    expect(
      _source(signatureStatus: 404).fetch(),
      _failsWith(ClientManifestProblem.unsigned),
    );
  });

  test('a signature that is not one is refused', () async {
    for (final text in ['', '<html></html>', base64Encode([1, 2, 3])]) {
      await expectLater(
        _source(signature: utf8.encode(text)).fetch(),
        _failsWith(ClientManifestProblem.wrongSignature),
        reason: text,
      );
    }
  });

  test('a manifest changed after signing is refused', () {
    final changed = utf8.encode(
      utf8.decode(_manifest).replaceFirst('0.2.0', '9.2.0'),
    );
    expect(
      _source(manifest: changed).fetch(),
      _failsWith(ClientManifestProblem.wrongSignature),
    );
  });

  test('a signed body that is no manifest is malformed', () async {
    final valid = jsonDecode(utf8.decode(_manifest)) as Map<String, dynamic>;
    final badAsset = {
      ...(valid['assets'] as List).first as Map<String, dynamic>,
      'sha256': 'abc',
    };
    final bodies = [
      'not json',
      '[]',
      jsonEncode({...valid, 'public_api_major': '1'}),
      jsonEncode({...valid, 'build': 'latest'}),
      jsonEncode({
        ...valid,
        'assets': [badAsset],
      }),
    ];
    for (final text in bodies) {
      final body = utf8.encode(text);
      await expectLater(
        _source(manifest: body, signature: await _sign(body)).fetch(),
        _failsWith(ClientManifestProblem.malformed),
        reason: text,
      );
    }
  });

  test('an unreachable host or a server error is unreachable', () async {
    final failing = ClientManifestSource(
      client: MockClient((_) async => throw http.ClientException('no route')),
    );
    final silent = ClientManifestSource(
      client: MockClient((_) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 20),
    );
    for (final source in [
      failing,
      silent,
      _source(manifestStatus: 503),
      _source(manifestStatus: 404),
      _source(signatureStatus: 503),
    ]) {
      await expectLater(
        source.fetch(),
        _failsWith(ClientManifestProblem.unreachable),
      );
    }
  });
}
