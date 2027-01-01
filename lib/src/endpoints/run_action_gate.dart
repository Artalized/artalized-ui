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

import 'endpoint_list_controller.dart';

/// Fallback reason when no endpoint name is available.
const String runActionsBlockedReason =
    'Run actions are disabled: this server is unreachable or runs an '
    'unsupported API version';

/// True when the active endpoint may receive run actions (pause, resume,
/// cancel, approve, launch). Hosts without an endpoint controller (offline
/// harnesses) are never blocked.
bool runActionsAllowed(BuildContext context) {
  final controller = _controllerOf(context);
  return controller == null || controller.activeAllowsRunActions;
}

/// Tooltip text explaining a blocked run action, or null when allowed.
String? runActionsBlockedMessage(BuildContext context) {
  final controller = _controllerOf(context);
  if (controller == null || controller.activeAllowsRunActions) {
    return null;
  }
  final name = controller.active?.name;
  return name == null
      ? runActionsBlockedReason
      : 'Run actions are disabled: $name is unreachable or runs an '
            'unsupported API version';
}

/// Wraps [child] in a tooltip carrying the blocked reason when blocked.
Widget withRunActionGate(BuildContext context, Widget child) {
  final message = runActionsBlockedMessage(context);
  return message == null ? child : Tooltip(message: message, child: child);
}

EndpointListController? _controllerOf(BuildContext context) {
  EndpointListController? controller;
  try {
    controller = Provider.of<EndpointListController>(context);
  } on ProviderNotFoundException {
    controller = null;
  }
  return controller;
}
