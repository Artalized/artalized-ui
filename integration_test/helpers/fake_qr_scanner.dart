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

import 'package:artalized_ui/artalized_ui.dart';
import 'package:flutter/widgets.dart';

/// Scripted [QrScanner]: returns queued payloads in order (null once empty,
/// i.e. a cancelled scan) and counts invocations.
class FakeQrScanner implements QrScanner {
  FakeQrScanner({this.isSupported = true, List<String?> payloads = const []})
      : _payloads = List<String?>.of(payloads);

  @override
  final bool isSupported;

  final List<String?> _payloads;
  int scanCount = 0;

  void enqueue(String? payload) => _payloads.add(payload);

  @override
  Future<String?> scan(BuildContext context) async {
    scanCount++;
    return _payloads.isEmpty ? null : _payloads.removeAt(0);
  }
}
