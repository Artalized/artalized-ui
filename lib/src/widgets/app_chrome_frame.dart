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

/// Stacks the app-wide banners above every route and owns the top system
/// inset (the phone status bar) for both.
///
/// The banners sit above the Navigator, so no route's Scaffold pads them:
/// without this frame they draw underneath the status bar on Android and iOS,
/// while the route below still adds the inset again and leaves an empty band.
/// The frame pads the banners clear of the inset once and removes it from the
/// route's [MediaQuery], so the inset is consumed exactly once. On desktop the
/// inset is zero and the layout is unchanged.
class AppChromeFrame extends StatelessWidget {
  const AppChromeFrame({
    super.key,
    required this.banners,
    required this.child,
  });

  final List<Widget> banners;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      // Paints the status-bar band in the app's own background rather than
      // the platform window's default.
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: banners),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
