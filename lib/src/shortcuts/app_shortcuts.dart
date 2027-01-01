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
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Single shared source of keyboard-shortcut bindings and wording for the
/// whole app (REQ-UI-085 AC-003), mirroring `AppTooltips`'s existing role
/// for tooltip strings: one `static const` group per surface, each a small
/// class exposing one getter per catalogued shortcut, so a call site reads
/// `AppShortcuts.editor.undo` next to `AppTooltips.editor.undo` -- "keyed
/// the same way" is literally true, not just a description.
///
/// This file is pure data: it declares WHICH key combination fires WHICH
/// action id on WHICH surface, never HOW that action id is wired to a live
/// callback. A shortcut is declared once as platform-neutral
/// [ShortcutChord]s (REQ-UI-097 AC-007); [AppShortcut.activatorsFor] resolves
/// them for one [ShortcutPlatform]: the primary modifier is Cmd on macOS and
/// Ctrl elsewhere, and on the web target a chord a browser reserves for
/// itself takes the Alt modifier instead. Three wiring mechanisms consume it
/// (see each surface's own screen file):
///   - the pipeline editor and run monitor surfaces are hosted as workbench
///     pages, so their actions are dispatched through the shell-level
///     `ShortcutActionRegistry` (see shortcut_action_registry.dart) --
///     [shellActivatorMap] covers exactly those two surfaces plus the
///     global and palette actions.
///   - the pipeline launcher is a modal dialog, not a workbench page (opened
///     via `showDialog`, a sibling route to the shell rather than a
///     descendant of it, so a shell-level `Shortcuts` ancestor cannot reach
///     it), so its two actions are bound locally in
///     `pipeline_launcher_screen.dart` via [launcherActivatorMap].
///   - the canvas zoom/reset/fit actions are bound by each canvas renderer
///     on its own focus subtree via [canvasActivatorMap], so they only fire
///     on the canvas that holds focus.
abstract final class AppShortcuts {
  const AppShortcuts._();

  static const global = GlobalShortcuts._();
  static const editor = EditorShortcuts._();
  static const monitor = MonitorShortcuts._();
  static const launcher = LauncherShortcuts._();
  static const palette = PaletteShortcuts._();
  static const canvas = CanvasShortcuts._();

  /// The full catalog, grouped by surface in declaration order -- the
  /// single enumeration the shortcuts sheet and the registry-completeness
  /// test both read.
  static List<AppShortcut> get all => <AppShortcut>[
    ...global.all,
    ...editor.all,
    ...monitor.all,
    ...launcher.all,
    ...palette.all,
    ...canvas.all,
  ];

  static AppShortcut byId(String id) =>
      all.firstWhere((shortcut) => shortcut.id == id);

  /// The full catalog grouped by [AppShortcut.surface], in declaration
  /// order -- what the shortcuts sheet renders.
  static Map<String, List<AppShortcut>> get bySurface {
    final grouped = <String, List<AppShortcut>>{};
    for (final shortcut in all) {
      grouped
          .putIfAbsent(shortcut.surface, () => <AppShortcut>[])
          .add(shortcut);
    }
    return grouped;
  }

  /// Every catalogued activator that the shell-level dispatcher
  /// (`ShortcutActionRegistry` via `WorkbenchShortcutsHost`) should
  /// recognise -- every surface except [launcher] (bound locally) and
  /// [canvas] (bound by each canvas on its own focus subtree).
  static Map<ShortcutActivator, Intent> get shellActivatorMap => _intentMap(
    <AppShortcut>[...global.all, ...editor.all, ...monitor.all, ...palette.all],
  );

  /// The launcher's own two activators, bound locally in
  /// `pipeline_launcher_screen.dart` (see this file's doc comment).
  static Map<ShortcutActivator, Intent> get launcherActivatorMap =>
      _intentMap(launcher.all);

  /// The canvas zoom/reset/fit activators, bound by each canvas renderer
  /// around its own focus subtree (REQ-UI-097 AC-005).
  static Map<ShortcutActivator, Intent> get canvasActivatorMap =>
      _intentMap(canvas.all);

  static Map<ShortcutActivator, Intent> _intentMap(
    List<AppShortcut> shortcuts,
  ) {
    final map = <ShortcutActivator, Intent>{};
    for (final shortcut in shortcuts) {
      for (final activator in shortcut.activatorsFor(
        ShortcutPlatform.current,
      )) {
        map[activator] = AppShortcutIntent(
          shortcut.id,
          firesInTextField: shortcut.firesInTextFieldFor(activator),
        );
      }
    }
    return map;
  }
}

/// The platform facts a shortcut resolves against: whether the primary
/// modifier is Cmd (macOS) and whether the app runs as a web page, where the
/// browser reserves some chords for itself.
@immutable
class ShortcutPlatform {
  const ShortcutPlatform({required this.isMac, required this.isWeb});

  final bool isMac;
  final bool isWeb;

  /// Test hook: forces [current] to report the web target regardless of
  /// `kIsWeb`, which a VM test cannot flip.
  @visibleForTesting
  static bool? debugIsWebOverride;

  static ShortcutPlatform get current {
    final platform = defaultTargetPlatform;
    return ShortcutPlatform(
      isMac: platform == TargetPlatform.macOS || platform == TargetPlatform.iOS,
      isWeb: debugIsWebOverride ?? kIsWeb,
    );
  }

  /// The label of the primary modifier a hint shows.
  String get primaryModifierLabel => isMac ? 'Cmd' : 'Ctrl';
}

/// Keys a browser reserves when combined with Ctrl/Cmd (REQ-UI-097 AC-007):
/// new/close tab, new window, downloads, tab cycling and page-wise tab
/// switching.
final Set<LogicalKeyboardKey> _browserReservedKeys = <LogicalKeyboardKey>{
  LogicalKeyboardKey.keyW,
  LogicalKeyboardKey.keyT,
  LogicalKeyboardKey.keyN,
  LogicalKeyboardKey.keyJ,
  LogicalKeyboardKey.tab,
  LogicalKeyboardKey.pageUp,
  LogicalKeyboardKey.pageDown,
};

/// One platform-neutral key combination. [primary] means Cmd on macOS and
/// Ctrl elsewhere; [alt] is an explicit Alt modifier.
@immutable
class ShortcutChord {
  const ShortcutChord(
    this.key, {
    this.primary = false,
    this.shift = false,
    this.alt = false,
  });

  final LogicalKeyboardKey key;
  final bool primary;
  final bool shift;
  final bool alt;

  /// Whether a browser would take this chord before the page sees it when
  /// the app runs on the web.
  bool get isBrowserReserved => primary && _browserReservedKeys.contains(key);

  SingleActivator activatorFor(ShortcutPlatform platform) {
    final swapsToAlt = platform.isWeb && isBrowserReserved;
    final usesPrimary = primary && !swapsToAlt;
    return SingleActivator(
      key,
      control: usesPrimary && !platform.isMac,
      meta: usesPrimary && platform.isMac,
      alt: alt || swapsToAlt,
      shift: shift,
    );
  }
}

/// One catalogued shortcut: the action it triggers ([id]), what it does
/// ([label]), the key combination(s) that trigger it ([chords], resolved per
/// platform by [activatorsFor]), and which screen owns it ([surface], the
/// group heading the sheet renders it under).
class AppShortcut {
  const AppShortcut({
    required this.id,
    required this.label,
    required this.chords,
    required this.surface,
    this.keepsTextEditing = false,
  });

  final String id;
  final String label;
  final List<ShortcutChord> chords;
  final String surface;

  /// True for a shortcut whose chord a focused text field already owns for
  /// its own editing (undo, redo): it stays suppressed in a text field even
  /// though it is modified.
  final bool keepsTextEditing;

  /// The activators for [platform], without duplicates.
  List<SingleActivator> activatorsFor(ShortcutPlatform platform) {
    final resolved = <SingleActivator>[];
    for (final chord in chords) {
      final activator = chord.activatorFor(platform);
      if (!resolved.contains(activator)) resolved.add(activator);
    }
    return resolved;
  }

  /// The activators for the running platform.
  List<ShortcutActivator> get activators =>
      activatorsFor(ShortcutPlatform.current);

  /// Whether [activator] fires while a text field has focus: only a modified
  /// chord (Ctrl/Cmd or Alt held) does -- an unmodified or Shift-only key
  /// types a character -- and never one the text field edits with itself
  /// ([keepsTextEditing]).
  ///
  /// On macOS Alt (Option) with an arrow moves the caret by a word, so it stays
  /// with the field there.
  bool firesInTextFieldFor(
    SingleActivator activator, {
    ShortcutPlatform? platform,
  }) {
    final isModified = activator.control || activator.meta || activator.alt;
    final movesCaretByWord =
        (platform ?? ShortcutPlatform.current).isMac &&
        activator.alt &&
        (activator.trigger == LogicalKeyboardKey.arrowLeft ||
            activator.trigger == LogicalKeyboardKey.arrowRight);
    return isModified && !keepsTextEditing && !movesCaretByWord;
  }

  /// A human-readable rendering of the FIRST activator for the running
  /// platform (e.g. `"Ctrl+Z"`, `"Cmd+Z"`, `"Alt+W"` on the web), for a
  /// tooltip or the shortcuts sheet. Derived rather than stored so a
  /// duplicate hand-typed string can never drift from the activator it
  /// describes.
  String get displayLabel => displayLabelFor(ShortcutPlatform.current);

  String displayLabelFor(ShortcutPlatform platform) =>
      _displayLabelFor(activatorsFor(platform).first);
}

/// The single [Intent] type every catalogued shortcut resolves to --
/// [actionId] is looked up against a live callback at invoke time (either
/// the shell's `ShortcutActionRegistry` or a screen-local action map), so
/// adding a new catalogued shortcut never requires a new `Intent` subclass.
/// [firesInTextField] says whether the activator that produced this intent
/// still fires while a text field has focus.
@immutable
class AppShortcutIntent extends Intent {
  const AppShortcutIntent(this.actionId, {this.firesInTextField = false});

  final String actionId;
  final bool firesInTextField;
}

/// Shortcuts with no single owning screen -- the command palette opener and
/// the shortcuts sheet itself, plus the app-wide actions reachable from
/// anywhere in the workbench.
class GlobalShortcuts {
  const GlobalShortcuts._();

  AppShortcut get openPalette => const AppShortcut(
    id: 'global.openPalette',
    label: 'Open command palette',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyK, primary: true),
    ],
  );

  // Two chords for one physical key combo: GTK's Linux embedder reports
  // a real Shift+/ press as LogicalKeyboardKey.question rather than
  // LogicalKeyboardKey.slash+shift, so both logical keys must be registered
  // or the shortcut never fires outside a synthetic test that injects
  // LogicalKeyboardKey.slash directly. The question chord still needs
  // `shift: true`: a real Shift+/ press keeps physical Shift held down
  // when the shifted `question` logical key event fires, so an activator
  // without `shift: true` (whose implicit default is "shift must NOT be
  // held") can never match it (bug-003).
  AppShortcut get showShortcuts => const AppShortcut(
    id: 'global.showShortcuts',
    label: 'Show keyboard shortcuts',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.slash, shift: true),
      ShortcutChord(LogicalKeyboardKey.question, shift: true),
    ],
  );

  AppShortcut get toggleTheme => const AppShortcut(
    id: 'global.toggleTheme',
    label: 'Toggle theme',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyL, primary: true, shift: true),
    ],
  );

  AppShortcut get openSettings => const AppShortcut(
    id: 'global.openSettings',
    label: 'Open settings',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.comma, primary: true),
    ],
  );

  AppShortcut get openIncidents => const AppShortcut(
    id: 'global.openIncidents',
    label: 'Open incidents',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyI, primary: true, shift: true),
    ],
  );

  // REQ-UI-136: the pages visited, like a browser's history.
  AppShortcut get goBack => const AppShortcut(
    id: 'global.goBack',
    label: 'Back to the previous page',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.arrowLeft, alt: true),
    ],
  );

  AppShortcut get goForward => const AppShortcut(
    id: 'global.goForward',
    label: 'Forward to the next page',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.arrowRight, alt: true),
    ],
  );

  AppShortcut get toggleSidebar => const AppShortcut(
    id: 'global.toggleSidebar',
    label: 'Toggle sidebar',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyB, primary: true),
    ],
  );

  AppShortcut get toggleBottomPanel => const AppShortcut(
    id: 'global.toggleBottomPanel',
    label: 'Toggle bottom panel',
    surface: 'Global',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyJ, primary: true),
    ],
  );

  AppShortcut get focusNextRegion => const AppShortcut(
    id: 'global.focusNextRegion',
    label: 'Focus next region',
    surface: 'Global',
    chords: <ShortcutChord>[ShortcutChord(LogicalKeyboardKey.f6)],
  );

  AppShortcut get focusPreviousRegion => const AppShortcut(
    id: 'global.focusPreviousRegion',
    label: 'Focus previous region',
    surface: 'Global',
    chords: <ShortcutChord>[ShortcutChord(LogicalKeyboardKey.f6, shift: true)],
  );

  List<AppShortcut> get all => <AppShortcut>[
    openPalette,
    showShortcuts,
    toggleTheme,
    openSettings,
    openIncidents,
    goBack,
    goForward,
    toggleSidebar,
    toggleBottomPanel,
    focusNextRegion,
    focusPreviousRegion,
  ];
}

/// Shortcuts owned by the pipeline editor screen chrome.
class EditorShortcuts {
  const EditorShortcuts._();

  // Undo and redo stay with a focused text field's own editing.
  AppShortcut get undo => const AppShortcut(
    id: 'editor.undo',
    label: 'Undo',
    surface: 'Pipeline editor',
    keepsTextEditing: true,
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyZ, primary: true),
    ],
  );

  AppShortcut get redo => const AppShortcut(
    id: 'editor.redo',
    label: 'Redo',
    surface: 'Pipeline editor',
    keepsTextEditing: true,
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyZ, primary: true, shift: true),
      ShortcutChord(LogicalKeyboardKey.keyY, primary: true),
    ],
  );

  AppShortcut get save => const AppShortcut(
    id: 'editor.save',
    label: 'Save pipeline',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyS, primary: true),
    ],
  );

  // Ctrl/Cmd+E is deliberately shared with `monitor.editPipeline` -- the
  // editor and the run monitor are never both the active workbench page, so
  // the shell dispatcher resolves it by which surface currently registered
  // a handler (see `ShortcutActionRegistry`'s own doc comment).
  AppShortcut get toggleView => const AppShortcut(
    id: 'editor.toggleView',
    label: 'Toggle canvas/YAML view',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyE, primary: true),
    ],
  );

  AppShortcut get addNode => const AppShortcut(
    id: 'editor.addNode',
    label: 'Add node',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyN, primary: true, shift: true),
    ],
  );

  // Ctrl/Cmd+Shift+T is deliberately shared with `monitor.runTestCases` --
  // see [toggleView]'s doc comment for why the reuse is safe.
  AppShortcut get stubRun => const AppShortcut(
    id: 'editor.stubRun',
    label: 'Run stub run',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyT, primary: true, shift: true),
    ],
  );

  AppShortcut get pipelineSettings => const AppShortcut(
    id: 'editor.pipelineSettings',
    label: 'Pipeline settings',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.comma, primary: true, shift: true),
    ],
  );

  // Ctrl/Cmd+R is deliberately shared with `monitor.startRun` -- see
  // [toggleView]'s doc comment for why the reuse is safe.
  AppShortcut get run => const AppShortcut(
    id: 'editor.run',
    label: 'Run pipeline',
    surface: 'Pipeline editor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyR, primary: true),
    ],
  );

  List<AppShortcut> get all => <AppShortcut>[
    undo,
    redo,
    save,
    toggleView,
    addNode,
    stubRun,
    pipelineSettings,
    run,
  ];
}

/// Shortcuts owned by the run monitor screen chrome.
class MonitorShortcuts {
  const MonitorShortcuts._();

  // Shares Ctrl/Cmd+E with `editor.toggleView` -- see that getter's doc
  // comment.
  AppShortcut get editPipeline => const AppShortcut(
    id: 'monitor.editPipeline',
    label: 'Edit pipeline',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyE, primary: true),
    ],
  );

  // Shares Ctrl/Cmd+Shift+T with `editor.stubRun` -- see that getter's doc
  // comment.
  AppShortcut get runTestCases => const AppShortcut(
    id: 'monitor.runTestCases',
    label: 'Run test cases',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyT, primary: true, shift: true),
    ],
  );

  AppShortcut get toggleThreads => const AppShortcut(
    id: 'monitor.toggleThreads',
    label: 'Open All threads pane',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyC, primary: true, shift: true),
    ],
  );

  AppShortcut get toggleRenderer => const AppShortcut(
    id: 'monitor.toggleRenderer',
    label: 'Switch canvas/list renderer',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyD, primary: true, shift: true),
    ],
  );

  // Shares Ctrl/Cmd+R with `editor.run` -- see that getter's doc comment.
  AppShortcut get startRun => const AppShortcut(
    id: 'monitor.startRun',
    label: 'Run / Restart',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.keyR, primary: true),
    ],
  );

  AppShortcut get stopRun => const AppShortcut(
    id: 'monitor.stopRun',
    label: 'Stop run',
    surface: 'Run monitor',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.period, primary: true),
    ],
  );

  List<AppShortcut> get all => <AppShortcut>[
    editPipeline,
    runTestCases,
    toggleThreads,
    toggleRenderer,
    startRun,
    stopRun,
  ];
}

/// Shortcuts owned by the pipeline launcher dialog. Bound locally in
/// `pipeline_launcher_screen.dart` via [AppShortcuts.launcherActivatorMap]
/// (see `AppShortcuts`'s own doc comment for why).
class LauncherShortcuts {
  const LauncherShortcuts._();

  AppShortcut get submit => const AppShortcut(
    id: 'launcher.submit',
    label: 'Run',
    surface: 'Launcher',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.enter, primary: true),
    ],
  );

  AppShortcut get cancel => const AppShortcut(
    id: 'launcher.cancel',
    label: 'Cancel',
    surface: 'Launcher',
    chords: <ShortcutChord>[ShortcutChord(LogicalKeyboardKey.escape)],
  );

  List<AppShortcut> get all => <AppShortcut>[submit, cancel];
}

/// The command palette's own navigation (arrow keys, Enter, Escape) is
/// bound locally on the palette's search field (see
/// `palette/command_palette.dart`) rather than catalogued as an
/// [AppShortcut] -- it is never suppressed by text-field focus (the field
/// itself always has focus while the palette is open) and never listed in
/// the shortcuts sheet as a separate binding. This group exists so
/// `AppShortcuts` still exposes one getter per surface, mirroring
/// `AppTooltips`.
class PaletteShortcuts {
  const PaletteShortcuts._();

  List<AppShortcut> get all => const <AppShortcut>[];
}

/// Shortcuts for the shared DAG canvas (used by both the editor and the run
/// monitor). Bound by each canvas on its own focus subtree through
/// [AppShortcuts.canvasActivatorMap], so they act only on the canvas that
/// holds focus and never inside a text field.
class CanvasShortcuts {
  const CanvasShortcuts._();

  // Plus is Shift+= on most layouts, so the shifted and unshifted `equal`
  // and `add` keys are all accepted, alongside the numeric keypad.
  AppShortcut get zoomIn => const AppShortcut(
    id: 'canvas.zoomIn',
    label: 'Zoom in',
    surface: 'Canvas',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.equal, primary: true),
      ShortcutChord(LogicalKeyboardKey.equal, primary: true, shift: true),
      ShortcutChord(LogicalKeyboardKey.add, primary: true),
      ShortcutChord(LogicalKeyboardKey.add, primary: true, shift: true),
      ShortcutChord(LogicalKeyboardKey.numpadAdd, primary: true),
    ],
  );

  AppShortcut get zoomOut => const AppShortcut(
    id: 'canvas.zoomOut',
    label: 'Zoom out',
    surface: 'Canvas',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.minus, primary: true),
      ShortcutChord(LogicalKeyboardKey.numpadSubtract, primary: true),
    ],
  );

  AppShortcut get resetZoom => const AppShortcut(
    id: 'canvas.resetZoom',
    label: 'Reset zoom to 100%',
    surface: 'Canvas',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.digit0, primary: true),
      ShortcutChord(LogicalKeyboardKey.numpad0, primary: true),
    ],
  );

  AppShortcut get fitToView => const AppShortcut(
    id: 'canvas.fitToView',
    label: 'Fit diagram to viewport',
    surface: 'Canvas',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.digit9, primary: true),
      ShortcutChord(LogicalKeyboardKey.numpad9, primary: true),
    ],
  );

  // REQ-UI-038 AC-006: opens the connected quick-add menu on the node that
  // is selected in the editor canvas.
  AppShortcut get quickAdd => const AppShortcut(
    id: 'canvas.quickAdd',
    label: 'Add a node connected to the selected node',
    surface: 'Canvas',
    chords: <ShortcutChord>[
      ShortcutChord(LogicalKeyboardKey.enter, primary: true),
      ShortcutChord(LogicalKeyboardKey.numpadEnter, primary: true),
    ],
  );

  List<AppShortcut> get all => <AppShortcut>[
    zoomIn,
    zoomOut,
    resetZoom,
    fitToView,
    quickAdd,
  ];
}

String _displayLabelFor(SingleActivator activator) {
  final parts = <String>[];
  if (activator.control) parts.add('Ctrl');
  if (activator.meta) parts.add('Cmd');
  if (activator.alt) parts.add('Alt');
  if (activator.shift) parts.add('Shift');
  parts.add(_glyphFor(activator.trigger, activator.shift));
  return parts.join('+');
}

String _glyphFor(LogicalKeyboardKey key, bool shift) {
  if (key == LogicalKeyboardKey.slash) return shift ? '?' : '/';
  if (key == LogicalKeyboardKey.comma) return ',';
  if (key == LogicalKeyboardKey.period) return '.';
  if (key == LogicalKeyboardKey.equal) return '+';
  if (key == LogicalKeyboardKey.minus) return '-';
  if (key == LogicalKeyboardKey.enter) return 'Enter';
  if (key == LogicalKeyboardKey.escape) return 'Esc';
  final label = key.keyLabel;
  return label.length == 1 ? label.toUpperCase() : label;
}
