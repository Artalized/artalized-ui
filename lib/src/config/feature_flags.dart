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

import 'package:flutter/foundation.dart';

// Runtime feature flags for gradual rollout of new capabilities.
// Observed via [ChangeNotifier] so the UI reacts to flag changes.
class FeatureFlags extends ChangeNotifier {
  // REQ-UI-083 AC-001: the canvas DAG renderer is the default monitor
  // renderer; the toggle in the monitor AppBar still switches back to
  // `ListDagRenderer` and, from there, back to canvas.
  bool _useCanvasRenderer = true;

  bool get useCanvasRenderer => _useCanvasRenderer;

  set useCanvasRenderer(bool value) {
    if (_useCanvasRenderer == value) return;
    _useCanvasRenderer = value;
    notifyListeners();
  }

  // REQ-UI-131: whether the run monitor draws every skipped node instead of
  // folding them into a count. Held here because it outlasts one monitor but
  // not the session.
  bool _showSkippedNodes = false;

  bool get showSkippedNodes => _showSkippedNodes;

  set showSkippedNodes(bool value) {
    if (_showSkippedNodes == value) return;
    _showSkippedNodes = value;
    notifyListeners();
  }
}
