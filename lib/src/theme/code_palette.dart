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

// REQ-UI-101: the code-syntax colour set the YAML/JSON highlighters should
// paint from. Before this file, `yaml_syntax_highlighter.dart` painted keys
// with `accentText`, strings with `status.succeeded`, anchors with
// `status.running` and block markers with `status.waitingForHuman` -- the
// brand accent and the run-state palette leaking into syntax highlighting,
// which has nothing to do with either concept. Modelled on
// `status_palette.dart` / `node_kind_palette.dart` so it plugs into
// `AppTokens` the same way. Its values are generated from
// `house-style/tokens.json` (REQ-UI-137).
export 'house_style.g.dart' show CodePalette;
