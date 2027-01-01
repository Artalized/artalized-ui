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

sealed class EndpointAddressResult {
  const EndpointAddressResult();
}

class ParsedEndpointAddress extends EndpointAddressResult {
  const ParsedEndpointAddress(this.url, {this.suggestedName});

  final String url;
  final String? suggestedName;
}

class RejectedEndpointAddress extends EndpointAddressResult {
  const RejectedEndpointAddress(this.message);

  final String message;
}

/// Single validation authority for server addresses typed, scanned or opened
/// from a link.
class EndpointAddressParser {
  const EndpointAddressParser._();

  static const String _linkScheme = 'artalized';
  static const String _linkHost = 'connect';

  static EndpointAddressResult parseUrl(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty || uri == null) {
      return const RejectedEndpointAddress('Enter a server address.');
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return const RejectedEndpointAddress(
        'Address must start with http:// or https://',
      );
    }
    if (uri.host.isEmpty) {
      return const RejectedEndpointAddress('Address must include a host.');
    }
    if (uri.userInfo.isNotEmpty) {
      return const RejectedEndpointAddress(
        'Address must not contain a username or password.',
      );
    }
    if (uri.hasQuery || uri.hasFragment) {
      return const RejectedEndpointAddress(
        'Address must not contain a query or fragment.',
      );
    }
    final normalized = trimmed.endsWith('/') && trimmed.length > 1
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    return ParsedEndpointAddress(normalized);
  }

  /// QR codes and links share one grammar: a bare http(s) URL or
  /// `artalized://connect?url=<percent-encoded url>[&name=<label>]`.
  static EndpointAddressResult parsePayload(String raw) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || trimmed.isEmpty) {
      return const RejectedEndpointAddress(
        'QR code does not contain an Artalized server address',
      );
    }
    if (uri.scheme == 'http' || uri.scheme == 'https') {
      return parseUrl(trimmed);
    }
    if (uri.scheme != _linkScheme || uri.host != _linkHost) {
      return const RejectedEndpointAddress(
        'QR code does not contain an Artalized server address',
      );
    }
    final target = uri.queryParameters['url'];
    if (target == null || target.isEmpty) {
      return const RejectedEndpointAddress(
        'Link is missing the server url parameter',
      );
    }
    final inner = parseUrl(target);
    if (inner is! ParsedEndpointAddress) {
      return inner;
    }
    final label = uri.queryParameters['name']?.trim();
    return ParsedEndpointAddress(
      inner.url,
      suggestedName: (label == null || label.isEmpty) ? null : label,
    );
  }

  /// True for plain http to anything other than a loopback host.
  static bool isInsecureRemote(Uri uri) {
    return uri.scheme == 'http' && !isLoopback(uri);
  }

  static bool isLoopback(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'localhost' ||
        host == '::1' ||
        host == '[::1]' ||
        RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(host);
  }

  static String defaultNameFor(Uri uri) {
    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    return uri.hasPort && uri.port != defaultPort
        ? '${uri.host}:${uri.port}'
        : uri.host;
  }
}
