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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/app_tokens.dart';
import 'endpoint_list_controller.dart';
import 'endpoint_address_parser.dart';
import 'endpoint_probe.dart';
import 'server_endpoint.dart';

const String endpointUnreachableTag = 'Unreachable';

/// The warnings that apply to [endpoint], given its last probe.
List<String> endpointWarningTags(
  ServerEndpoint endpoint,
  EndpointProbeResult? probe,
) {
  final uri = Uri.tryParse(endpoint.url);
  return [
    if (uri != null && EndpointAddressParser.isInsecureRemote(uri)) 'Insecure',
    if (probe != null && !probe.reachable) endpointUnreachableTag,
    if (probe != null && probe.reachable && !probe.compatible)
      'Incompatible API',
  ];
}

/// Thin strip naming the active server on every route, so a user never
/// guesses which server a run action will hit.
class ActiveEndpointBanner extends StatelessWidget {
  const ActiveEndpointBanner({super.key});

  @override
  Widget build(BuildContext context) {
    EndpointListController? controller;
    try {
      controller = Provider.of<EndpointListController>(context);
    } on ProviderNotFoundException {
      controller = null;
    }
    final endpoint = controller?.active;
    if (controller == null || endpoint == null) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final tags = endpointWarningTags(
      endpoint,
      controller.probeResults[endpoint.id],
    );
    return Container(
      key: const ValueKey('active-endpoint-banner'),
      height: 24,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        border: Border(
          left: BorderSide(color: Color(endpoint.colorValue), width: 6),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: Row(
        children: [
          Flexible(
            child: Text(
              endpoint.name,
              key: const ValueKey('active-endpoint-banner-name'),
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
          for (final tag in tags) ...[
            const SizedBox(width: 8),
            Text(
              tag,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
