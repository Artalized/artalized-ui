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

import 'dart:async';

import 'package:flutter/material.dart';

// REQ-UI-089 AC-004: one shared relative-time formatter, replacing the three
// near-duplicate private helpers this requirement's planning pass found
// (`pipeline_overview_screen.dart`'s `_formatStartedAt`,
// the old projects screen's `_formatStartedAt`, plus the absolute-time
// `MonitorDetailSections.humanTime` this file's [formatAbsoluteTime] mirrors
// the shape of for the tooltip text).
//
// REQ-BUG-013 AC-003: [RelativeTimestamp] owns a `Timer.periodic` running at
// [RelativeTimestamp.refreshInterval] instead of staying purely reactive to
// ambient rebuilds. Labels on otherwise-idle screens (a completed run's card,
// an incidents list) went stale for minutes because nothing else on screen
// triggered a rebuild in between. One 30 s timer per visible label is cheap,
// freshness must not depend on an unrelated controller happening to notify,
// and 30 s is the AC's upper bound on staleness.

/// Local `YYYY-MM-DD` date of [instant], shared by [formatRelativeTime]'s
/// beyond-7-days fallback and [formatAbsoluteTime]'s date portion.
String _localDate(DateTime instant) {
  final local = instant.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}

/// Formats [instant] relative to [now] (defaults to [DateTime.now]) in
/// second/minute/hour/day buckets, falling back to the local `YYYY-MM-DD`
/// date once [instant] is more than 7 days in the past. A future [instant]
/// -- clock skew between client and server -- renders as `"just now"` rather
/// than a negative count.
String formatRelativeTime(DateTime instant, {DateTime? now}) {
  final reference = now ?? DateTime.now();
  final difference = reference.difference(instant);

  if (difference.isNegative) {
    return 'just now';
  }
  if (difference.inSeconds < 60) {
    return '${difference.inSeconds}s ago';
  }
  if (difference.inMinutes < 60) {
    return '${difference.inMinutes}m ago';
  }
  if (difference.inHours < 24) {
    return '${difference.inHours}h ago';
  }
  if (difference <= const Duration(days: 7)) {
    return '${difference.inDays}d ago';
  }
  return _localDate(instant);
}

/// [formatRelativeTime] over an ISO-8601 string, returning `null` when
/// [iso] fails to parse so call sites can fall back to the raw string --
/// the same fallback the three private helpers this function replaces
/// already used.
String? formatRelativeTimeIso(String iso, {DateTime? now}) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) {
    return null;
  }
  return formatRelativeTime(parsed, now: now);
}

/// The tooltip's absolute-time text: a local `YYYY-MM-DD HH:MM:SS` rendering
/// (the same shape as `MonitorDetailSections.humanTime`) followed by the
/// original ISO value, so the tooltip carries the absolute ISO string
/// AC-004 asks for. Falls back to [iso] unchanged when it does not parse.
String formatAbsoluteTime(String iso) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) {
    return iso;
  }
  final local = parsed.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  return '${_localDate(parsed)} $time ($iso)';
}

/// Renders [iso] as relative time (`"14m ago"`) with a [Tooltip] carrying
/// the absolute local time plus the original ISO value. Falls back to the
/// raw [iso] string with no tooltip when it does not parse. Refreshes its
/// own label every [refreshInterval] via an internal [Timer].
class RelativeTimestamp extends StatefulWidget {
  const RelativeTimestamp(this.iso, {super.key, this.style, this.clock});

  /// The ISO-8601 instant to render.
  final String iso;

  /// Optional text style; defaults to the ambient `DefaultTextStyle`.
  final TextStyle? style;

  /// Test seam for the "now" used to compute the relative label; defaults to
  /// [DateTime.now]. Not intended for production call sites.
  @visibleForTesting
  final DateTime Function()? clock;

  /// How often the label recomputes itself, independent of any parent
  /// rebuild. This is the AC-003 upper bound on staleness.
  static const refreshInterval = Duration(seconds: 30);

  @override
  State<RelativeTimestamp> createState() => _RelativeTimestampState();
}

class _RelativeTimestampState extends State<RelativeTimestamp> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(RelativeTimestamp.refreshInterval, (_) {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = (widget.clock ?? DateTime.now)();
    final relative = formatRelativeTimeIso(widget.iso, now: now);
    if (relative == null) {
      return Text(widget.iso, style: widget.style);
    }
    return Tooltip(
      message: formatAbsoluteTime(widget.iso),
      child: Text(relative, style: widget.style),
    );
  }
}
