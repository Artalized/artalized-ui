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
import 'package:qr_flutter/qr_flutter.dart';

import '../config/server_config.dart';
import '../theme/app_tokens.dart';
import 'pairing_payload.dart';

const _loopbackHosts = {'localhost', '127.0.0.1', '::1', '[::1]'};

/// Renders [payload] as a QR code; exposes the payload so tests assert on
/// state rather than pixels.
class PairingQrView extends StatelessWidget {
  const PairingQrView({super.key, required this.payload});

  final String payload;

  static const double _size = 220;

  @override
  Widget build(BuildContext context) {
    // Deliberately a light surface in every theme: many phone scanners fail
    // on inverted (light-on-dark) codes.
    return Container(
      color: AppQrColors.quietZone,
      padding: const EdgeInsets.all(AppSpacing.lg),
      // QrPainter rather than QrImageView: the latter wraps a LayoutBuilder,
      // which cannot report the intrinsic size an AlertDialog asks for.
      child: CustomPaint(
        size: const Size.square(_size),
        painter: QrPainter(
          data: payload,
          version: QrVersions.auto,
          eyeStyle: QrEyeStyle(
            eyeShape: QrEyeShape.square,
            color: AppQrColors.module,
          ),
          dataModuleStyle: QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.square,
            color: AppQrColors.module,
          ),
        ),
      ),
    );
  }
}

/// Shows the active server address as a QR code a phone can scan from the
/// login screen. The payload is the address only -- no secret (AC-005).
class PairingQrDialog extends StatelessWidget {
  const PairingQrDialog({super.key});

  static const qrKey = Key('pairing-qr');
  static const urlTextKey = Key('pairing-qr-url');
  static const closeKey = Key('pairing-qr-close');

  static const _guidance =
      'Scan this from the Artalized app on your phone before signing in. '
      'It contains only the server address -- you still sign in with Google.';

  @override
  Widget build(BuildContext context) {
    final url = context.watch<ServerConfig>().url;
    String? payload;
    String? failure;
    try {
      payload = pairingPayloadFor(url);
    } on ArgumentError catch (error) {
      failure = error.message.toString();
    }
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final isLoopback = _loopbackHosts.contains(host);
    final errorColor = Theme.of(context).colorScheme.error;
    return AlertDialog(
      title: const Text('Pair a device'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (payload != null) ...[
              PairingQrView(key: qrKey, payload: payload),
              const SizedBox(height: AppSpacing.md),
              SelectableText(payload, key: urlTextKey),
            ] else
              Text(
                'Cannot create a QR code: $failure',
                style: TextStyle(color: errorColor),
              ),
            const SizedBox(height: AppSpacing.md),
            const Text(_guidance),
            if (isLoopback) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'This address is only reachable from this computer, so another '
                'device cannot connect to it. Set a LAN or tunnel address in '
                'Settings first.',
                style: TextStyle(color: errorColor),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: closeKey,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

Future<void> showPairingQrDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const PairingQrDialog(),
  );
}
