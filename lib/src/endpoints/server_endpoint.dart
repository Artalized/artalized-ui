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

import 'endpoint_address_parser.dart';

/// Fixed endpoint colours, independent of the theme; each keeps AA contrast
/// against white label text.
const List<int> kEndpointPalette = <int>[
  0xFF1565C0,
  0xFF2E7D32,
  0xFF6A1B9A,
  0xFFC62828,
  0xFFAD1457,
  0xFF00695C,
  0xFF4E342E,
  0xFF37474F,
];

/// Id prefix of the endpoint that follows the discovered local server
/// (REQ-UI-108 AC-011); the first one takes exactly this id.
const String kManagedEndpointId = 'discovered-local';

int _endpointIdCounter = 0;

/// A saved server address. Holds addresses only -- never a token.
class ServerEndpoint {
  const ServerEndpoint({
    required this.id,
    required this.url,
    required this.name,
    required this.colorValue,
    this.insecureAcknowledged = false,
    this.discoverySource,
  });

  /// Creates an endpoint with a fresh opaque id so renames never move
  /// secure-storage keys.
  factory ServerEndpoint.create({
    required String url,
    required String name,
    int? colorValue,
    bool insecureAcknowledged = false,
  }) {
    _endpointIdCounter++;
    final id =
        '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '${_endpointIdCounter.toRadixString(36)}';
    return ServerEndpoint(
      id: id,
      url: url,
      name: name,
      colorValue: colorValue ?? kEndpointPalette.first,
      insecureAcknowledged: insecureAcknowledged,
    );
  }

  factory ServerEndpoint.fromJson(Map<String, dynamic> json) {
    return ServerEndpoint(
      id: json['id'] as String,
      url: json['url'] as String,
      name: json['name'] as String,
      colorValue: json['color'] as int,
      insecureAcknowledged: (json['insecure_acknowledged'] as bool?) ?? false,
      discoverySource: json['discovery_source'] as String?,
    );
  }

  final String id;
  final String url;
  final String name;
  final int colorValue;
  final bool insecureAcknowledged;

  /// Where discovery found this address; null for an entry the user owns.
  /// Only the managed entry carries one (see [isManaged]).
  final String? discoverySource;

  /// Names the stored login of this entry. It holds the address, so a login never
  /// goes to another server when the address of the entry changes. The managed
  /// entry is the user's own server on this computer, which keeps its login when
  /// it moves to another port.
  String get sessionKey =>
      isManaged && EndpointAddressParser.isLoopback(Uri.parse(url))
      ? id
      : '$id@$url';

  /// True for the entry discovery keeps pointed at the running local server.
  bool get isManaged =>
      discoverySource != null && id.startsWith(kManagedEndpointId);

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'url': url,
    'name': name,
    'color': colorValue,
    'insecure_acknowledged': insecureAcknowledged,
    if (discoverySource != null) 'discovery_source': discoverySource,
  };

  ServerEndpoint copyWith({
    String? url,
    String? name,
    int? colorValue,
    bool? insecureAcknowledged,
    String? discoverySource,
    bool detachDiscovery = false,
  }) {
    return ServerEndpoint(
      id: id,
      url: url ?? this.url,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      insecureAcknowledged: insecureAcknowledged ?? this.insecureAcknowledged,
      discoverySource: detachDiscovery
          ? null
          : (discoverySource ?? this.discoverySource),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ServerEndpoint &&
      other.id == id &&
      other.url == url &&
      other.name == name &&
      other.colorValue == colorValue &&
      other.insecureAcknowledged == insecureAcknowledged &&
      other.discoverySource == discoverySource;

  @override
  int get hashCode => Object.hash(
    id,
    url,
    name,
    colorValue,
    insecureAcknowledged,
    discoverySource,
  );
}
