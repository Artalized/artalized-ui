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

import '../models/pack.dart';
import '../theme/app_tokens.dart';
import 'packs_api_service.dart';

/// Asks the owner of the server for everything a pack needs, in one go. A pack
/// that lacks one of them cannot be used, so they are not offered one by one.
class PackPermissionsDialog extends StatefulWidget {
  const PackPermissionsDialog({
    super.key,
    required this.missing,
    required this.service,
    required this.allowLabel,
  });

  final MissingPackPermissions missing;
  final PacksApiService service;
  final String allowLabel;

  static const allowKey = Key('pack-permissions-allow');
  static const notNowKey = Key('pack-permissions-not-now');
  static const errorKey = Key('pack-permissions-error');

  /// Shows the dialog; true once the pack holds the permissions.
  static Future<bool> show(
    BuildContext context, {
    required MissingPackPermissions missing,
    required PacksApiService service,
    String allowLabel = 'Allow all',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => PackPermissionsDialog(
          missing: missing,
          service: service,
          allowLabel: allowLabel,
        ),
      ) ??
      false;

  @override
  State<PackPermissionsDialog> createState() => _PackPermissionsDialogState();
}

class _PackPermissionsDialogState extends State<PackPermissionsDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _allow() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      for (final capability in widget.missing.capabilities) {
        await widget.service.allowPermission(widget.missing.pack, capability);
      }
    } on PackApiException catch (failure) {
      error = failure.message;
    } catch (failure) {
      error = '$failure';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final mayAllow = widget.missing.mayAllow;
    return AlertDialog(
      title: Text('What "${widget.missing.pack}" needs'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            Text(
              mayAllow
                  ? 'The pipelines in this pack can only be used after you '
                        'allow all of this:'
                  : 'The pipelines in this pack can only be used after the '
                        'owner of this server allows all of this:',
            ),
            for (final capability in widget.missing.capabilities)
              _PermissionRow(capability: capability),
            if (mayAllow)
              const Text(
                'This also holds for later runs, whoever starts them. You can '
                'take it back on the Packs page.',
              ),
            if (error != null)
              SelectableText(
                error,
                key: PackPermissionsDialog.errorKey,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: PackPermissionsDialog.notNowKey,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(mayAllow ? 'Not now' : 'Close'),
        ),
        if (mayAllow)
          FilledButton(
            key: PackPermissionsDialog.allowKey,
            onPressed: _busy ? null : _allow,
            child: Text(widget.allowLabel),
          ),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.capability});

  final String capability;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AppSpacing.sm,
    children: [
      const Icon(Icons.key_outlined, size: AppIconSize.row),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              PackPermission.labelOf(capability),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(PackPermission.explanationOf(capability)),
          ],
        ),
      ),
    ],
  );
}
