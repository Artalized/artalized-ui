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

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import 'add_endpoint_dialog.dart';

/// Listens for incoming artalized://connect links and opens the add dialog
/// prefilled. A link never adds silently: the user's confirmation and the
/// insecure acknowledgement still apply.
class EndpointLinkIntake extends StatefulWidget {
  const EndpointLinkIntake({
    super.key,
    required this.navigatorKey,
    required this.child,
    this.linkStream,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  /// Injectable for tests; defaults to the OS link stream on platforms that
  /// deliver links.
  final Stream<Uri>? linkStream;

  @override
  State<EndpointLinkIntake> createState() => _EndpointLinkIntakeState();
}

class _EndpointLinkIntakeState extends State<EndpointLinkIntake> {
  StreamSubscription<Uri>? _subscription;

  @override
  void initState() {
    super.initState();
    final stream = widget.linkStream ?? _platformStream();
    _subscription = stream?.listen(_onLink);
  }

  Stream<Uri>? _platformStream() {
    Stream<Uri>? stream;
    try {
      stream = AppLinks().uriLinkStream;
    } on Object {
      stream = null;
    }
    return stream;
  }

  void _onLink(Uri uri) {
    final context = widget.navigatorKey.currentContext;
    if (uri.scheme == 'artalized' && uri.host == 'connect' && context != null) {
      showAddEndpointDialog(context, initialPayload: uri.toString());
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
