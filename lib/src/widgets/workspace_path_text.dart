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

/// Renders a filesystem workspace path as a single truncated line, with the
/// full path available via tooltip on hover/long-press.
///
/// Used on the Projects overview list tile and the project page header to
/// surface `Project.workspacePath` without breaking the surrounding layout
/// when the path is long.
class WorkspacePathText extends StatelessWidget {
  const WorkspacePathText({super.key, required this.path, this.style});

  /// The full workspace path to display.
  final String path;

  /// Optional text style; defaults to the ambient `DefaultTextStyle`.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: path,
      child: Text(
        path,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
