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

import 'client_release.dart';
import 'client_update_status.dart';
import 'server_update_status.dart';

/// Whether the newest client and the newest server share a public API major.
enum PairCompatibility { compatible, incompatible, unknown }

/// The one install a user may start now.
enum UpdateOffer { none, client, server }

/// Why a newer client is not offered.
enum ClientHoldReason {
  /// The release has no package this client can install.
  noPackage,

  /// The host of this web client still serves the old version.
  outdatedHost,

  /// It would lose the connected server, which cannot follow from here.
  serverApiMajor,
}

/// What the two halves of a check allow, in the order that never strands the
/// client: a newer client first, the server only after it.
class UpdatePlan {
  const UpdatePlan({
    required this.client,
    required this.server,
    required this.clientPublicApiMajor,
    required this.platform,
    this.isHostOutdated = false,
  });

  final ClientUpdateStatus client;
  final ServerUpdateStatus server;

  /// The major the running client pins.
  final int clientPublicApiMajor;

  /// The manifest's name for the platform this client can update itself on, or
  /// null when it cannot.
  final String? platform;

  /// Whether a reload of this web client for the newer release gave the old
  /// version again.
  final bool isHostOutdated;

  /// The package of the newer release for this platform, if there is one.
  ClientReleaseAsset? get clientAsset =>
      client.isNewer ? client.release?.assetFor(platform) : null;

  /// Why the newer client is held back; null when it is offered or when there
  /// is no newer one.
  ClientHoldReason? get clientHoldReason {
    final release = client.release;
    if (release == null || !client.isNewer) {
      return null;
    }
    if (clientAsset == null) {
      return ClientHoldReason.noPackage;
    }
    if (isHostOutdated) {
      return ClientHoldReason.outdatedHost;
    }
    return _keepsServer(release) ? null : ClientHoldReason.serverApiMajor;
  }

  UpdateOffer get offer {
    if (client.isNewer && clientHoldReason == null) {
      return UpdateOffer.client;
    }
    // The running client must still speak to the server it installs.
    return server.canUpgrade &&
            server.newestPublicApiMajor == clientPublicApiMajor
        ? UpdateOffer.server
        : UpdateOffer.none;
  }

  /// Compares the newest client with the newest server.
  PairCompatibility get newestPair {
    final serverMajor = server.newestPublicApiMajor;
    if (client.state != ClientCheckState.ok || serverMajor == null) {
      return PairCompatibility.unknown;
    }
    final clientMajor = client.isNewer
        ? client.release!.publicApiMajor
        : clientPublicApiMajor;
    return clientMajor == serverMajor
        ? PairCompatibility.compatible
        : PairCompatibility.incompatible;
  }

  /// Whether [release] can still use the connected server, now or after an
  /// upgrade this user can start from it. A server whose major is unknown is
  /// taken to serve the running client's.
  bool _keepsServer(ClientRelease release) {
    final serverMajor = server.runningPublicApiMajor ?? clientPublicApiMajor;
    return release.publicApiMajor == serverMajor ||
        (server.canUpgrade &&
            server.newestPublicApiMajor == release.publicApiMajor);
  }
}
