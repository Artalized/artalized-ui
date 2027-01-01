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

import '../connection/connection_controller.dart';
import '../connection/connection_status.dart';
import '../theme/app_tokens.dart';
import 'active_endpoint_banner.dart';
import 'endpoint_list_controller.dart';
import 'endpoint_probe.dart';
import 'endpoint_switcher_sheet.dart';
import 'server_endpoint.dart';

/// Shows the active endpoint and opens the switcher on tap. Renders nothing
/// when no [EndpointListController] is provided (offline harnesses).
class EndpointChip extends StatelessWidget {
  const EndpointChip({super.key, this.iconOnly = false});

  static const chipKey = Key('endpoint-chip');

  /// Colour dot with initial; the name, the connection state and the warnings
  /// move into the tooltip and semantics label.
  final bool iconOnly;

  @override
  Widget build(BuildContext context) {
    EndpointListController? controller;
    try {
      controller = context.watch<EndpointListController>();
    } on ProviderNotFoundException {
      controller = null;
    }
    final active = controller?.active;
    if (controller == null || active == null) {
      return const SizedBox.shrink();
    }
    final probe = controller.probeResults[active.id];
    final insecure = active.url.startsWith('http://');
    final incompatible = probe != null && probe.reachable && !probe.compatible;
    final colour = Color(active.colorValue);
    final glyph = incompatible
        ? Icons.error_outline
        : insecure
        ? Icons.lock_open
        : null;
    final swatch = iconOnly
        ? CircleAvatar(
            radius: 14,
            backgroundColor: colour,
            child: Text(
              active.name.isEmpty ? '?' : active.name[0],
              style: AppTypeScale.label.copyWith(
                color: AppSwatchColors.onSwatch,
              ),
            ),
          )
        : Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
          );
    final body = iconOnly
        ? ExcludeSemantics(child: swatch)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              swatch,
              const SizedBox(width: 8),
              Flexible(
                child: Text(active.name, overflow: TextOverflow.ellipsis),
              ),
              if (glyph != null) ...[
                const SizedBox(width: 4),
                Icon(glyph, size: 14),
              ],
              const Icon(Icons.unfold_more, size: 16),
            ],
          );
    // REQ-UI-130: only the swatch form states more than the name. The labelled
    // form is the sign-in screen's, before any connection check has run.
    final description = [
      active.name,
      if (iconOnly) ..._stateWords(context, active, probe),
    ].join(', ');
    return Tooltip(
      message: 'Server: $description',
      child: Semantics(
        button: true,
        label: 'Server $description',
        child: InkWell(
          key: chipKey,
          borderRadius: AppRadius.cardRadius,
          onTap: () => showEndpointSwitcher(context),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.sm),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: iconOnly ? 48 : 180),
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  List<String> _stateWords(
    BuildContext context,
    ServerEndpoint endpoint,
    EndpointProbeResult? probe,
  ) {
    final connection = context.watch<ConnectionController?>();
    return [
      if (connection != null) connection.status.label,
      // The connection word already says whether the server is reachable.
      ...endpointWarningTags(
        endpoint,
        probe,
      ).where((tag) => tag != endpointUnreachableTag),
    ];
  }
}

/// Colour used for an endpoint swatch elsewhere in the switcher.
Color endpointColour(ServerEndpoint endpoint) => Color(endpoint.colorValue);
