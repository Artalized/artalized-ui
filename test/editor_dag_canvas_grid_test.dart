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

import 'package:flutter_test/flutter_test.dart';

import 'package:artalized_ui/src/editor/editor_dag_canvas.dart';

void main() {
  group('EditorDagCanvas grid', () {
    test('gridPitch is 16 logical pixels', () {
      expect(EditorDagCanvas.gridPitch, 16.0);
    });
  });

  group('snapToGrid', () {
    test('rounds to the nearest pitch multiple', () {
      expect(snapToGrid(17.0, 16.0, min: 0), 16.0);
      expect(snapToGrid(25.0, 16.0, min: 0), 32.0);
      expect(snapToGrid(8.0, 16.0, min: 0), 16.0);
      expect(snapToGrid(7.9, 16.0, min: 0), 0.0);
    });

    test('clamps to at least min', () {
      expect(snapToGrid(2.0, 16.0, min: 32.0), 32.0);
    });

    test('the padding floor used by the canvas is respected', () {
      // Mirrors _onBodyPanEnd's call: a candidate near the origin never
      // snaps below the canvas padding constant (32.0).
      expect(snapToGrid(5.0, EditorDagCanvas.gridPitch, min: 32.0), 32.0);
    });
  });
}
