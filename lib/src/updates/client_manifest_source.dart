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

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:http/http.dart' as http;

import '../config/release_manifest_public_key.dart';
import 'client_release.dart';

/// Why the client manifest cannot be used.
enum ClientManifestProblem { unreachable, unsigned, wrongSignature, malformed }

class ClientManifestException implements Exception {
  const ClientManifestException(this.problem);

  final ClientManifestProblem problem;

  @override
  String toString() => 'ClientManifestException: ${problem.name}';
}

/// Fetches `latest.json` and trusts it only under the built-in key.
class ClientManifestSource {
  ClientManifestSource({
    http.Client? client,
    Uri? manifestUrl,
    this.publicKey = releaseManifestPublicKey,
    this.timeout = const Duration(seconds: 10),
  })  : _client = client ?? http.Client(),
        manifestUrl = manifestUrl ?? defaultManifestUrl;

  static final Uri defaultManifestUrl =
      Uri.parse('https://artalized.com/downloads/client/latest.json');

  static const int _signatureLength = 64;

  // The pure-Dart SHA-512: the browser's own one is missing on a plain
  // http:// origin, where a self-hosted web client may well run.
  static final Ed25519 _ed25519 = DartEd25519(sha512: const DartSha512());

  final http.Client _client;
  final Uri manifestUrl;

  /// Base64 of the raw Ed25519 public key.
  final String publicKey;
  final Duration timeout;

  /// The newest release, or a [ClientManifestException].
  Future<ClientRelease> fetch() async {
    final signatureUrl = manifestUrl.replace(path: '${manifestUrl.path}.sig');
    final (manifest, signature) = await _getBoth(manifestUrl, signatureUrl);
    if (manifest.statusCode != 200) {
      throw const ClientManifestException(ClientManifestProblem.unreachable);
    }
    if (signature.statusCode == 404) {
      throw const ClientManifestException(ClientManifestProblem.unsigned);
    }
    if (signature.statusCode != 200) {
      throw const ClientManifestException(ClientManifestProblem.unreachable);
    }
    // The signature covers the exact bytes, so it is checked before parsing.
    if (!await _isSigned(manifest.bodyBytes, signature.bodyBytes)) {
      throw const ClientManifestException(ClientManifestProblem.wrongSignature);
    }
    return _parse(manifest.bodyBytes);
  }

  Future<(http.Response, http.Response)> _getBoth(Uri first, Uri second) async {
    try {
      return await (_get(first), _get(second)).wait;
    } catch (_) {
      throw const ClientManifestException(ClientManifestProblem.unreachable);
    }
  }

  Future<http.Response> _get(Uri url) => _client.get(url).timeout(timeout);

  Future<bool> _isSigned(Uint8List manifest, Uint8List encodedSignature) async {
    final Uint8List signature;
    try {
      signature = base64Decode(ascii.decode(encodedSignature).trim());
    } on FormatException {
      return false;
    }
    return signature.length == _signatureLength &&
        await _ed25519.verify(
          manifest,
          signature: Signature(
            signature,
            publicKey: SimplePublicKey(
              base64Decode(publicKey),
              type: KeyPairType.ed25519,
            ),
          ),
        );
  }

  ClientRelease _parse(Uint8List bytes) {
    try {
      return ClientRelease.fromJson(jsonDecode(utf8.decode(bytes)));
    } on FormatException {
      throw const ClientManifestException(ClientManifestProblem.malformed);
    }
  }
}
