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

// REQ-UI-101: one canonical icon per concept. The audit found several
// concepts rendered with two different Material Symbols variants (filled vs.
// outlined) depending on which screen drew them -- the same idea reading as
// two different glyphs is chrome drift, the same class of bug as two
// widgets picking two different colours for the same status. Canonical
// choices below follow the majority variant already shipped, ties going to
// outlined (the specimen page's own default family); status glyphs instead
// follow `StatusPalette.iconForState`, which already had a single answer.
// `design_token_scan_test.dart` (task-07) enforces that no base icon name
// appears in two variants anywhere under `ui/lib/src`.
// The table is generated from `house-style/tokens.json` (REQ-UI-137).
export 'house_style.g.dart' show AppIcons;
