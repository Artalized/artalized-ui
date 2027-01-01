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

import '../models/dag_snapshot.dart';
import 'house_style.g.dart';

export 'house_style.g.dart' show NodeKindPalette;

// Every node kind carries its own distinct identity colour. A DAG run's state
// is already legible from its shape -- it ends at the failed node, or stops at
// the running or waiting one -- so the node outline is given to kind identity
// and status is carried only by the labelled status badge. Because status
// never paints the outline or the card, kind hues no longer compete with the
// status palette on the same surface, and purple/periwinkle are acceptable
// here (only the layout accent must stay non-purple).
//
// Each kind colour renders as a 2px outline, a solid icon chip and the kind
// label, so it is held to 3:1 against `card` as a non-text colour and to
// WCAG AA 4.5:1 as label text -- both enforced by theme_contrast_test.dart.
//
// The hues are generated from `house-style/tokens.json` (REQ-UI-137); this
// file maps the client's node kinds onto them.
extension NodeKindLookup on NodeKindPalette {
  /// The identity colour for [kind]. Total over [DagNodeKind] -- an
  /// exhaustive switch with no default arm, so a new enum member is a
  /// compile error here rather than a silently-missing colour.
  Color forKind(DagNodeKind kind) => switch (kind) {
    DagNodeKind.agent => agent,
    DagNodeKind.script => script,
    DagNodeKind.pipeline => pipeline,
    DagNodeKind.hitl => hitl,
    DagNodeKind.review => review,
    DagNodeKind.start => start,
    DagNodeKind.watch => watch,
    DagNodeKind.agentRouter => logic,
    DagNodeKind.fanOut => fanOut,
    DagNodeKind.merge => merge,
  };
}
