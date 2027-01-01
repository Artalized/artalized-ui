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

import '../shell/unsaved_changes.dart';
import '../theme/app_tokens.dart';
import 'add_endpoint_dialog.dart';
import 'endpoint_list_controller.dart';
import 'endpoint_probe.dart';
import 'server_endpoint.dart';

const Key endpointSwitcherKey = Key('endpoint-switcher');
const Key endpointAddKey = Key('endpoint-add');
Key endpointRowKey(String id) => Key('endpoint-row-$id');
Key endpointRowMenuKey(String id) => Key('endpoint-row-menu-$id');
Key endpointRowIncompatibleKey(String id) =>
    Key('endpoint-row-incompatible-$id');
Key endpointRowSourceKey(String id) => Key('endpoint-row-source-$id');
Key endpointRowInsecureKey(String id) => Key('endpoint-row-insecure-$id');

/// Opens the switcher and probes every saved endpoint.
Future<void> showEndpointSwitcher(BuildContext context) {
  final controller = context.read<EndpointListController>();
  controller.probeAll();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) =>
        ChangeNotifierProvider<EndpointListController>.value(
          value: controller,
          child: _EndpointSwitcher(parentContext: context),
        ),
  );
}

class _EndpointSwitcher extends StatelessWidget {
  const _EndpointSwitcher({required this.parentContext});

  final BuildContext parentContext;

  Future<void> _switchTo(
    EndpointListController controller,
    ServerEndpoint endpoint,
  ) async {
    if (endpoint.id != controller.active?.id &&
        !await confirmLeaveWorkbench(parentContext)) {
      return;
    }
    await controller.select(endpoint.id);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<EndpointListController>();
    return SafeArea(
      child: SingleChildScrollView(
        key: endpointSwitcherKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final endpoint in controller.endpoints)
              _EndpointRow(
                endpoint: endpoint,
                active: endpoint.id == controller.active?.id,
                probe: controller.probeResults[endpoint.id],
                workbenchContext: parentContext,
                onSelect: () async {
                  Navigator.of(context).pop();
                  await _switchTo(controller, endpoint);
                },
              ),
            ListTile(
              key: endpointAddKey,
              leading: const Icon(Icons.add),
              title: const Text('Add server'),
              onTap: () async {
                Navigator.of(context).pop();
                // Whoever adds a server here wants to use it. A link that
                // another app opened saves without switching.
                final added = await showAddEndpointDialog(parentContext);
                if (added != null) await _switchTo(controller, added);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _EndpointRow extends StatelessWidget {
  const _EndpointRow({
    required this.endpoint,
    required this.active,
    required this.probe,
    required this.onSelect,
    required this.workbenchContext,
  });

  final ServerEndpoint endpoint;
  final bool active;
  final EndpointProbeResult? probe;
  final VoidCallback onSelect;

  /// Where the switcher was opened from: removing the active server leaves it.
  final BuildContext workbenchContext;

  @override
  Widget build(BuildContext context) {
    final result = probe;
    final reachability = result == null
        ? 'Checking'
        : result.reachable
        ? 'Reachable'
        : 'Unreachable';
    final details = <String>[
      endpoint.url,
      reachability,
      if (result != null && result.reachable)
        'API ${result.publicApiVersion ?? '?'}',
      if (result != null && result.reachable)
        result.serverVersion ?? 'server version not reported',
    ];
    final incompatible =
        result != null && result.reachable && !result.compatible;
    final insecure = endpoint.url.startsWith('http://');
    return ListTile(
      key: endpointRowKey(endpoint.id),
      onTap: onSelect,
      leading: CircleAvatar(
        radius: 10,
        backgroundColor: Color(endpoint.colorValue),
      ),
      title: Row(
        children: [
          Flexible(child: Text(endpoint.name, overflow: TextOverflow.ellipsis)),
          if (active)
            const Padding(
              padding: EdgeInsets.only(left: AppSpacing.xs),
              child: Icon(Icons.check, size: 16),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(details.join(' - ')),
          if (endpoint.discoverySource != null)
            Text(
              'Source: ${endpoint.discoverySource}',
              key: endpointRowSourceKey(endpoint.id),
            ),
          if (incompatible)
            Text(
              'Incompatible API',
              key: endpointRowIncompatibleKey(endpoint.id),
            ),
          if (insecure)
            Text('Insecure (HTTP)', key: endpointRowInsecureKey(endpoint.id)),
        ],
      ),
      trailing: PopupMenuButton<String>(
        key: endpointRowMenuKey(endpoint.id),
        onSelected: (action) => _handle(context, action),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'rename', child: Text('Rename')),
          PopupMenuItem(value: 'recolour', child: Text('Recolour')),
          PopupMenuItem(value: 'remove', child: Text('Remove')),
        ],
      ),
    );
  }

  Future<void> _handle(BuildContext context, String action) async {
    final controller = context.read<EndpointListController>();
    switch (action) {
      case 'rename':
        final name = await _promptName(context);
        if (name != null) await controller.rename(endpoint.id, name);
      case 'recolour':
        final colour = await _promptColour(context);
        if (colour != null) await controller.recolour(endpoint.id, colour);
      case 'remove':
        if (active && !await confirmLeaveWorkbench(workbenchContext)) return;
        final result = await controller.remove(endpoint.id);
        if (!result.isOk && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(result.message ?? 'Cannot remove.')),
          );
        }
    }
  }

  Future<String?> _promptName(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: endpoint.name),
    );
  }

  Future<int?> _promptColour(BuildContext context) {
    return showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Recolour server'),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in kEndpointPalette)
              InkWell(
                key: Key('endpoint-colour-$value'),
                onTap: () => Navigator.of(dialogContext).pop(value),
                child: CircleAvatar(backgroundColor: Color(value), radius: 16),
              ),
          ],
        ),
      ),
    );
  }
}

/// Owns its text controller so the field never outlives it while the dialog's
/// exit animation is still building.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename server'),
      content: TextField(controller: _controller, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
