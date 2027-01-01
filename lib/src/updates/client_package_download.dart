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
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'client_installer.dart';
import 'client_release.dart';

/// Downloads [asset] to [destination] and checks it against the SHA-256 of the
/// verified manifest. A download that fails or does not match is deleted.
///
/// [timeout] is the longest wait for the answer and for the next piece of it.
Future<void> downloadClientPackage(
  ClientReleaseAsset asset,
  File destination, {
  required http.Client client,
  void Function(double share)? onProgress,
  bool Function()? isCancelled,
  Duration timeout = const Duration(seconds: 30),
}) async {
  try {
    final digest = await _download(
      asset,
      destination,
      client,
      timeout,
      (share) {
        if (isCancelled?.call() ?? false) {
          throw installCancelled;
        }
        onProgress?.call(share);
      },
    );
    if (digest.toString() != asset.sha256) {
      throw const ClientInstallException(
        'The download does not match the checksum of the release, so it was '
        'deleted.',
      );
    }
  } catch (error) {
    if (await destination.exists()) {
      await destination.delete();
    }
    if (error is TimeoutException || error is http.ClientException) {
      throw const ClientInstallException('The download was interrupted.');
    }
    rethrow;
  }
}

Future<Digest> _download(
  ClientReleaseAsset asset,
  File destination,
  http.Client client,
  Duration timeout,
  void Function(double share) onPiece,
) async {
  final response = await client
      .send(http.Request('GET', asset.url))
      .timeout(timeout);
  if (response.statusCode != 200) {
    throw ClientInstallException(
      'The download failed: ${asset.url.host} answered '
      '${response.statusCode}.',
    );
  }
  Digest? digest;
  final hash = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback((all) => digest = all.single),
  );
  final file = await destination.open(mode: FileMode.write);
  var received = 0;
  try {
    await for (final piece in response.stream.timeout(timeout)) {
      received += piece.length;
      // More than the manifest says cannot match; stop before the disk fills.
      if (received > asset.size) {
        break;
      }
      hash.add(piece);
      await file.writeFrom(piece);
      onPiece(received / asset.size);
    }
  } finally {
    await file.close();
  }
  hash.close();
  return digest!;
}
