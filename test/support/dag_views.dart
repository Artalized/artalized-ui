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

/// The view that draws every node of [snapshot] as a card of its own: skipped
/// nodes do not fold. For tests that are not about groups or folding.
DagView flatDagView(DagSnapshot snapshot) =>
    buildDagView(snapshot, openGroups: const {}, showSkipped: true);
