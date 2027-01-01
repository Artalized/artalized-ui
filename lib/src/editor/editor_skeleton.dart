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

import '../theme/app_tokens.dart';
import '../widgets/skeleton.dart';

/// REQ-UI-102 AC-8: replaces the bare `CircularProgressIndicator` the
/// editor and the sidebar YAML document tab used to show while
/// [PipelineEditorController.initialize] is in flight. A blank/spinning
/// screen gives no sense of the chrome that is about to appear; this
/// placeholder mirrors the pipelines list's own `SkeletonList` convention
/// -- a toolbar-height row, a canvas area with a few node-shaped blocks,
/// and a right-panel-width column -- so the real layout does not visibly
/// jump in when it replaces this.
///
/// [EditorSkeleton] is the canvas-mode placeholder; [EditorSkeleton.yaml]
/// builds the YAML-mode variant (stacked line-width bars instead of node
/// blocks). Neither shows a spinner.
class EditorSkeleton extends StatelessWidget {
  const EditorSkeleton({super.key}) : _isYaml = false;

  const EditorSkeleton.yaml({super.key}) : _isYaml = true;

  static const Key rootKey = Key('editor-skeleton');
  static const Key yamlKey = Key('editor-skeleton-yaml');

  final bool _isYaml;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final color = colors.skeleton;

    return Container(
      key: _isYaml ? EditorSkeleton.yamlKey : EditorSkeleton.rootKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolbarRow(color),
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _isYaml ? _buildYamlLines(color) : _buildCanvas(color),
                ),
                const VerticalDivider(width: 1),
                _buildRightPanel(color),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbarRow(Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          SkeletonBlock(width: 96, height: 32, color: color),
          const SizedBox(width: AppSpacing.md),
          SkeletonBlock(width: 32, height: 32, color: color),
          const Spacer(),
          SkeletonBlock(width: 88, height: 32, color: color),
        ],
      ),
    );
  }

  Widget _buildCanvas(Color color) {
    // A handful of node-shaped blocks scattered across the canvas area,
    // standing in for a small parsed graph.
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Stack(
        children: [
          Positioned(
            left: 24,
            top: 16,
            child: SkeletonBlock(width: 120, height: 56, color: color),
          ),
          Positioned(
            left: 220,
            top: 96,
            child: SkeletonBlock(width: 120, height: 56, color: color),
          ),
          Positioned(
            left: 24,
            top: 176,
            child: SkeletonBlock(width: 120, height: 56, color: color),
          ),
        ],
      ),
    );
  }

  Widget _buildYamlLines(Color color) {
    const widthFactors = [0.9, 0.6, 0.75, 0.4, 0.85, 0.5, 0.7, 0.3];
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final factor in widthFactors)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: FractionallySizedBox(
                widthFactor: factor,
                child: SkeletonBlock(width: double.infinity, height: 10, color: color),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRightPanel(Color color) {
    return SizedBox(
      width: 280,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBlock(width: 140, height: 14, color: color),
            const SizedBox(height: AppSpacing.md),
            for (var i = 0; i < 4; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: SkeletonBlock(width: double.infinity, height: 32, color: color),
              ),
          ],
        ),
      ),
    );
  }
}
