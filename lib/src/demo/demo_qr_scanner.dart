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

import '../pairing/qr_scanner.dart';

/// Demo-only [QrScanner] (REQ-UI-080): stands in for the camera so the offline
/// demo, which runs on Linux desktop, can exercise the "Scan to connect" flow.
/// The real build uses `CameraQrScanner`.
class DemoQrScanner implements QrScanner {
  const DemoQrScanner();

  static const validKey = Key('demo-qr-valid');
  static const malformedKey = Key('demo-qr-malformed');

  /// A plausible LAN address; the demo HTTP client answers any URL.
  static const validPayload = 'http://192.168.1.50:8765';

  /// A Wi-Fi style QR: a camera decodes any QR, so the payload is validated.
  static const malformedPayload = 'WIFI:S:cafe;T:WPA;P:hunter2;;';

  @override
  bool get isSupported => true;

  @override
  Future<String?> scan(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Demo QR scanner'),
        content: const Text('Choose which QR code the camera "sees".'),
        actions: [
          TextButton(
            key: validKey,
            onPressed: () => Navigator.of(dialogContext).pop(validPayload),
            child: const Text('Scan demo server QR'),
          ),
          TextButton(
            key: malformedKey,
            onPressed: () => Navigator.of(dialogContext).pop(malformedPayload),
            child: const Text('Scan an unrelated QR'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }
}
