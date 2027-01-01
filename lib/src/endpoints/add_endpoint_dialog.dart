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

import '../pairing/qr_scanner.dart';
import '../theme/app_tokens.dart';
import 'endpoint_address_parser.dart';
import 'endpoint_list_controller.dart';
import 'server_endpoint.dart';

/// Adds a saved endpoint, or edits [editing]. Every intake route (typed URL,
/// pasted payload, QR scan, incoming link) converges here, so validation and
/// the insecure acknowledgement cannot be bypassed.
///
/// [initialPayload] prefills from a QR or link payload without saving.
///
/// Completes with the saved endpoint, or null when nothing was saved. Saving
/// never switches to it: the caller decides.
Future<ServerEndpoint?> showAddEndpointDialog(
  BuildContext context, {
  ServerEndpoint? editing,
  String? initialPayload,
}) {
  // Read here, not in the builder: a switch right after saving replaces the
  // screen behind [context] while the closing dialog still rebuilds.
  final controller = context.read<EndpointListController>();
  final scanner = _scannerOf(context);
  return showDialog<ServerEndpoint>(
    context: context,
    builder: (_) => _AddEndpointDialog(
      editing: editing,
      initialPayload: initialPayload,
      controller: controller,
      scanner: scanner,
    ),
  );
}

QrScanner? _scannerOf(BuildContext context) {
  QrScanner? scanner;
  try {
    scanner = Provider.of<QrScanner>(context, listen: false);
  } on ProviderNotFoundException {
    scanner = null;
  }
  return scanner;
}

class _AddEndpointDialog extends StatefulWidget {
  const _AddEndpointDialog({
    required this.editing,
    required this.initialPayload,
    required this.controller,
    required this.scanner,
  });

  final ServerEndpoint? editing;
  final String? initialPayload;
  final EndpointListController controller;
  final QrScanner? scanner;

  @override
  State<_AddEndpointDialog> createState() => _AddEndpointDialogState();
}

class _AddEndpointDialogState extends State<_AddEndpointDialog> {
  late final TextEditingController _url;
  late final TextEditingController _name;
  final TextEditingController _payload = TextEditingController();
  late int _colour;
  bool _acknowledged = false;
  bool _nameEdited = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    _url = TextEditingController(text: editing?.url ?? '');
    _name = TextEditingController(text: editing?.name ?? '');
    _colour =
        editing?.colorValue ??
        kEndpointPalette[widget.controller.endpoints.length %
            kEndpointPalette.length];
    _acknowledged = editing?.insecureAcknowledged ?? false;
    _nameEdited = editing != null;
    _url.addListener(_onUrlChanged);
    final initial = widget.initialPayload;
    if (initial != null) {
      _payload.text = initial;
      _applyPayload(initial);
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    _payload.dispose();
    super.dispose();
  }

  Uri? get _uri {
    final parsed = EndpointAddressParser.parseUrl(_url.text);
    return parsed is ParsedEndpointAddress ? Uri.tryParse(parsed.url) : null;
  }

  bool get _insecure {
    final uri = _uri;
    return uri != null && EndpointAddressParser.isInsecureRemote(uri);
  }

  void _onUrlChanged() {
    final uri = _uri;
    setState(() {
      _error = null;
      if (!_nameEdited && uri != null) {
        _name.text = EndpointAddressParser.defaultNameFor(uri);
      }
    });
  }

  void _applyPayload(String raw) {
    final result = EndpointAddressParser.parsePayload(raw);
    setState(() {
      if (result is ParsedEndpointAddress) {
        _error = null;
        _url.removeListener(_onUrlChanged);
        _url.text = result.url;
        _url.addListener(_onUrlChanged);
        final suggested =
            result.suggestedName ??
            EndpointAddressParser.defaultNameFor(Uri.parse(result.url));
        _name.text = suggested;
        _nameEdited = result.suggestedName != null;
        _acknowledged = false;
      } else {
        _error = (result as RejectedEndpointAddress).message;
      }
    });
  }

  Future<void> _scan() async {
    final scanned = await widget.scanner!.scan(context);
    if (scanned != null && mounted) {
      _payload.text = scanned;
      _applyPayload(scanned);
    }
  }

  Future<void> _save() async {
    final editing = widget.editing;
    final controller = widget.controller;
    EndpointEditResult result;
    if (editing == null) {
      result = await controller.add(
        url: _url.text,
        name: _name.text,
        colorValue: _colour,
        insecureAcknowledged: _acknowledged,
      );
    } else {
      result = await controller.updateUrl(
        editing.id,
        _url.text,
        insecureAcknowledged: _acknowledged,
      );
      if (result.isOk) {
        result = await controller.rename(editing.id, _name.text);
      }
      if (result.isOk) {
        result = await controller.recolour(editing.id, _colour);
      }
    }
    if (!mounted) {
      return;
    }
    if (result.isOk) {
      final saved = result.endpoint;
      Navigator.of(context).pop(saved);
      if (saved != null) {
        controller.probe(saved.id);
      }
    } else {
      setState(() => _error = result.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canScan = widget.scanner?.isSupported ?? false;
    final needsAck = _insecure;
    final canSave = _uri != null && (!needsAck || _acknowledged);
    return AlertDialog(
      title: Text(widget.editing == null ? 'Add server' : 'Edit server'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('add-endpoint-url'),
                controller: _url,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Server address',
                  hintText: 'https://artalized.example.com',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('add-endpoint-name'),
                controller: _name,
                onChanged: (_) => _nameEdited = true,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (var index = 0; index < kEndpointPalette.length; index++)
                    InkWell(
                      key: ValueKey('add-endpoint-colour-$index'),
                      customBorder: const CircleBorder(),
                      onTap: () =>
                          setState(() => _colour = kEndpointPalette[index]),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: Color(kEndpointPalette[index]),
                        child: _colour == kEndpointPalette[index]
                            ? const Icon(
                                Icons.check,
                                size: 16,
                                color: AppSwatchColors.onSwatch,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('add-endpoint-payload'),
                controller: _payload,
                onChanged: (value) {
                  if (value.trim().isNotEmpty) {
                    _applyPayload(value);
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Paste QR or link payload',
                ),
              ),
              if (canScan)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('add-endpoint-scan'),
                    onPressed: _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan QR code'),
                  ),
                ),
              if (needsAck) ...[
                const SizedBox(height: 8),
                Text(
                  'This address uses plain http to a remote host. Traffic, '
                  'including your sign-in, is not encrypted.',
                  style: TextStyle(color: scheme.error),
                ),
                CheckboxListTile(
                  key: const ValueKey('add-endpoint-insecure-ack'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _acknowledged,
                  onChanged: (value) =>
                      setState(() => _acknowledged = value ?? false),
                  title: const Text(
                    'I understand this connection is not encrypted',
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  key: const ValueKey('add-endpoint-error'),
                  style: TextStyle(color: scheme.error),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Saving an address grants no access. The server decides at '
                'sign-in whether your Google account is allowed.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('add-endpoint-save'),
          onPressed: canSave ? _save : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
