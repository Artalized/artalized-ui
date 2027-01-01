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

import 'workbench_destination.dart';
import 'workbench_page.dart';

/// REQ-UI-136: where the user is in the workbench -- a rail destination or a
/// run monitor / pipeline editor page, exactly one of the two. What the history
/// holds and what a relaunch restores.
@immutable
class WorkbenchLocation {
  const WorkbenchLocation.destination(WorkbenchDestination this.destination)
    : page = null;
  const WorkbenchLocation.page(WorkbenchPage this.page) : destination = null;

  /// Shown when nothing was recorded, and on a project switched to.
  static const landing = WorkbenchLocation.destination(
    WorkbenchDestination.overview,
  );

  final WorkbenchDestination? destination;
  final WorkbenchPage? page;

  /// Identifies the surface: two locations with one id show the same thing.
  String get id => page?.id ?? 'destination:${destination!.name}';

  Map<String, dynamic> toMap() => <String, dynamic>{
    'destination': destination?.name,
    'page': page?.toMap(),
  };

  /// The location persisted as [raw], or null when it names neither a known
  /// destination nor a usable page.
  static WorkbenchLocation? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final rawPage = raw['page'];
    if (rawPage is Map) {
      final page = WorkbenchPage.fromMap(Map<String, dynamic>.from(rawPage));
      if (page != null) return WorkbenchLocation.page(page);
    }
    final destination = WorkbenchDestination.fromName(raw['destination']);
    return destination == null
        ? null
        : WorkbenchLocation.destination(destination);
  }

  @override
  bool operator ==(Object other) =>
      other is WorkbenchLocation &&
      other.destination == destination &&
      other.page == page;

  @override
  int get hashCode => Object.hash(destination, page);
}
