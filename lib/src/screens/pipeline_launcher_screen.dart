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
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../endpoints/run_action_gate.dart';
import '../models/hitl_input.dart';
import '../models/pipeline.dart';
import '../models/project.dart';
import '../packs/pack_permissions_dialog.dart';
import '../packs/packs_api_service.dart';
import '../pipelines/pipeline_launcher_api_service.dart';
import '../pipelines/pipeline_launcher_preferences.dart';
import '../running/launched_runs_registry.dart';
import '../shell/open_run_monitor.dart';
import '../shell/workbench_page_controller.dart';
import '../shortcuts/app_shortcuts.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/error_notice.dart';
import '../window/window_title.dart';

// REQ-UI-086 AC-003: every required input's label carries an explicit
// marker, applied here in one place rather than once per field type. A
// dynamic descriptor never reaches this helper -- it renders through
// `_DynamicDescriptorRow`, which uses the raw label.
String _fieldLabel(InputDescriptor descriptor) =>
    descriptor.isRequired ? '${descriptor.label} *' : descriptor.label;

// Unified pre-run input form (REQ-UI-034).
//
// On entry the screen calls `pipeline.scan_inputs` (REQ-SERVER-019) and renders
// one form covering all returned descriptors regardless of source. Each
// descriptor is rendered according to its `type`; descriptors with
// `dynamic: true` appear as informational rows only. Empty descriptor lists
// skip the form entirely and trigger immediately (AC-005). Last-supplied values
// are persisted per project+pipeline and pre-filled on relaunch (AC-006).
// Client-side validation (required field + per-type) runs before triggering
// (AC-009).
class PipelineLauncherScreen extends StatefulWidget {
  const PipelineLauncherScreen({
    super.key,
    required this.project,
    required this.pipeline,
    this.launcherService,
    this.preferencesOverride,
    this.embedded = false,
    this.onLaunched,
    this.pageController,
  });

  final Project project;
  final Pipeline pipeline;

  // Optional overrides for tests; default to provider/instance values.
  final PipelineLauncherApiService? launcherService;
  final PipelineLauncherPreferences? preferencesOverride;

  // REQ-UI-102 AC-5: explicit override for the page controller used to open
  // the run-monitor page after a successful launch. Only needed when this
  // screen is hosted from a route pushed on the root navigator (e.g. a
  // `Dialog.fullscreen`) where `WorkbenchPageController` may not be reachable
  // via `context.read` -- most callers leave this null and rely on the
  // provider lookup.
  final WorkbenchPageController? pageController;

  // REQ-UI-086: when true, renders as a bare form (no Scaffold/AppBar/
  // bottomNavigationBar) sized by its parent -- the shape the docked launch
  // panel hosts. The two remaining standalone callers
  // (`pipeline_editor_screen.dart`, `pipeline_monitor_screen.dart`) keep
  // showing this screen inside a `Dialog.fullscreen`, so the standalone path
  // stays and defaults on.
  final bool embedded;

  // REQ-UI-086: closes the screen when [embedded]. The docked panel is not a
  // pushed route, so `Navigator.pop` (the non-embedded path) would pop the
  // enclosing workbench route instead of the panel. Invoked both after a
  // successful launch and when the user cancels -- either way the panel goes
  // away.
  final VoidCallback? onLaunched;

  static const loadingKey = Key('launcher-loading');
  static const errorKey = Key('launcher-error');
  static const submitButtonKey = Key('launcher-submit-button');
  static const cancelButtonKey = Key('launcher-cancel-button');
  // REQ-UI-064 AC-001: the binding-profile ("Mock"/"Real") selector. Hidden
  // entirely when fewer than two profiles resolve for the pipeline.
  static const bindingProfileSelectorKey = Key(
    'launcher-binding-profile-selector',
  );

  // REQ-UI-102 AC-4: the read-only display for a single/declared binding
  // profile, shown whenever the dropdown (>= 2 profiles) is not.
  static const bindingProfileDisplayKey = Key('launcher-binding-profile-display');

  // REQ-UI-102 AC-4: the visible reason text beside a disabled Launch run
  // button.
  static const launchDisabledReasonKey = Key('launcher-launch-disabled-reason');

  // REQ-UI-102 AC-5: shown when the server's reply omits `run_id`, so there
  // is nothing to open a monitor page for.
  static const runIdMissingKey = Key('launcher-run-id-missing');

  static Key fieldKey(String inputId) => Key('launcher-field-$inputId');
  static Key dynamicRowKey(String inputId) => Key('launcher-dynamic-$inputId');
  static Key validationErrorKey(String inputId) =>
      Key('launcher-valerr-$inputId');

  @override
  State<PipelineLauncherScreen> createState() => _PipelineLauncherScreenState();
}

class _PipelineLauncherScreenState extends State<PipelineLauncherScreen> {
  late final PipelineLauncherApiService _service;
  late final PipelineLauncherPreferences _prefs;

  // Null while loading; set after scan completes.
  List<InputDescriptor>? _descriptors;
  // Full-page error (scan failure or empty-trigger failure).
  String? _scanError;
  // REQ-UI-098 AC-005: the raw exception behind [_scanError], kept separate
  // so the screen renders a sentence with a Details affordance instead of
  // the raw exception text inline.
  Object? _scanErrorDetails;
  // Inline error shown in form after a failed trigger attempt.
  String? _submitError;
  bool _isSubmitting = false;

  // Form values keyed by inputId.
  final Map<String, String> _values = {};
  // Validation errors keyed by inputId.
  final Map<String, String> _validationErrors = {};
  // Local branch names for `InputType.branch` pickers (all branch inputs share
  // the pipeline's single workspace). Empty until loaded; on failure the branch
  // field degrades to a free-text field.
  List<String> _branches = const [];

  // REQ-UI-064 AC-001: binding profiles resolvable for this pipeline (via
  // `pipeline.bindings.list`). Empty until loaded, or on best-effort failure
  // -- either way the selector stays hidden and the trigger omits
  // `binding_profile`, falling back to the pipeline's own declared default
  // server-side (unchanged pre-REQ-UI-064 behaviour).
  List<String> _bindingProfiles = const [];
  String? _selectedBindingProfile;

  // REQ-UI-102 AC-5: set when a launch succeeded but the reply carried no
  // `run_id` -- there is nothing to open, and the submit button stays
  // disabled for this panel instance to prevent a double launch.
  bool _runIdMissing = false;

  @override
  void initState() {
    super.initState();
    _service =
        widget.launcherService ?? context.read<PipelineLauncherApiService>();
    _prefs = widget.preferencesOverride ?? PipelineLauncherPreferences();
    _loadScan();
  }

  Future<void> _loadScan() async {
    setState(() {
      _descriptors = null;
      _scanError = null;
      _scanErrorDetails = null;
    });
    try {
      final descriptors = await _service.scanInputs(widget.pipeline.id);
      if (!mounted) return;

      // REQ-UI-064 AC-001/AC-002: resolve the binding-profile choice before
      // either trigger path (form submit or the no-descriptor immediate
      // trigger below) — both must carry the resolved profile.
      await _loadBindingProfiles();
      if (!mounted) return;

      // REQ-UI-034 AC-005: an empty descriptor list skips the form and triggers
      // immediately. REQ-UI-064 bug-001: that shortcut also skipped the
      // binding-profile selector, making it unreachable for a pipeline that
      // declares no pre-launch inputs (e.g. the `agent-dialogue` demo), so the
      // user could never pick "Real (live LLM)". When a genuine choice exists
      // the launcher therefore still renders -- showing the selector alone --
      // and the run is triggered explicitly from the Run button. With fewer
      // than two resolvable profiles there is nothing to choose and the
      // immediate trigger is preserved unchanged.
      // REQ-UI-102 AC-4: the docked panel (embedded) must never launch a
      // run merely because it was opened -- a launch is an explicit user
      // action (pressing Launch run). The standalone dialog/compact paths
      // are opened by an explicit Run press already, so they keep the
      // immediate trigger for a genuinely input-free pipeline.
      if (descriptors.isEmpty &&
          _bindingProfiles.length < 2 &&
          !widget.embedded) {
        await _triggerImmediate();
        return;
      }

      // AC-006: pre-fill from persisted last-supplied values.
      final savedValues = await _prefs.load(
        widget.project.id,
        widget.pipeline.id,
      );
      if (!mounted) return;

      final initial = <String, String>{};
      for (final d in descriptors) {
        if (d.isDynamic) continue;
        if (d.type == InputType.boolean) {
          // Always seed a boolean so the checkbox has a defined state.
          initial[d.inputId] = savedValues[d.inputId] ?? 'false';
        } else if (savedValues.containsKey(d.inputId)) {
          final saved = savedValues[d.inputId]!;
          // Skip stale choice values that are no longer in the choices list.
          if (d.type == InputType.choice &&
              d.choices.isNotEmpty &&
              !d.choices.contains(saved)) {
            continue;
          }
          initial[d.inputId] = saved;
        } else if (d.type == InputType.choice &&
            d.hasDefault &&
            d.choices.contains(d.defaultValue)) {
          // bug-003: preselect a choice input's declared default when there is
          // no persisted value. Without this the dropdown opened on the
          // redundant '— skip —' sentinel — which omits the input so the
          // engine applies the same default — making 'skip' and an explicit
          // pick of the default runtime-identical and confusing.
          initial[d.inputId] = d.defaultValue!;
        }
      }

      setState(() {
        _descriptors = descriptors;
        _values.addAll(initial);
      });

      // Branch-typed inputs are backed by a type-to-filter picker. Load the
      // workspace's local branches best-effort; the form is already usable
      // (the field falls back to free text until/if branches arrive).
      if (descriptors.any((d) => d.type == InputType.branch)) {
        _loadBranches();
      }
    } on PipelineLauncherApiException catch (e) {
      if (mounted) {
        setState(() {
          _scanError = 'Could not load this pipeline.';
          _scanErrorDetails = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _scanError = 'Could not load this pipeline.';
          _scanErrorDetails = e;
        });
      }
    }
  }

  Future<void> _loadBranches() async {
    try {
      final branches = await _service.listBranches(widget.pipeline.id);
      if (mounted) setState(() => _branches = branches);
    } catch (_) {
      // Best-effort: leave _branches empty so the branch field acts as a
      // plain free-text input rather than surfacing an error.
    }
  }

  // REQ-UI-064 AC-001: resolves the binding-profile selector's options and
  // preselects the pipeline's declared default (falling back to the first
  // resolved profile when the declared default itself does not resolve --
  // e.g. a pipeline declaring `binding_profile: mock` whose `mock` binding
  // file was removed).
  Future<void> _loadBindingProfiles() async {
    try {
      final profiles = await _service.listBindingProfiles(widget.pipeline.id);
      if (!mounted) return;
      setState(() {
        _bindingProfiles = profiles;
        _selectedBindingProfile =
            profiles.contains(widget.pipeline.declaredBindingProfile)
            ? widget.pipeline.declaredBindingProfile
            : (profiles.isNotEmpty ? profiles.first : null);
      });
    } catch (_) {
      // Best-effort: leave the selector hidden and omit binding_profile from
      // the trigger rather than surfacing an error — the server falls back
      // to the pipeline's own declared default.
      if (mounted) {
        setState(() {
          _bindingProfiles = const [];
          _selectedBindingProfile = null;
        });
      }
    }
  }

  // REQ-UI-064 AC-001: "mock"/"default" get the spec-mandated labels; any
  // further named profile (beyond the common mock/real pair) is offered
  // under its own raw name.
  static String _bindingProfileLabel(String profile) {
    switch (profile) {
      case 'mock':
        return 'Mock (scripted)';
      case 'default':
        return 'Real (live LLM)';
      default:
        return profile;
    }
  }

  // Starts the run. When a pack lacks permissions the server refuses before a
  // run exists: the owner is then asked for them and the start is repeated. A
  // pipeline can use several packs, so another one may be asked for next.
  Future<String?> _startAskingForPermissions(Map<String, String> inputs) async {
    final asked = <String>{};
    while (true) {
      try {
        return await _service.triggerPipeline(
          widget.pipeline.id,
          inputs: inputs,
          bindingProfile: _selectedBindingProfile,
        );
      } on PipelineLauncherApiException catch (refusal) {
        final missing = refusal.missingPermissions;
        if (missing == null || !mounted || !asked.add(missing.pack)) rethrow;
        final packs = Provider.of<PacksApiServiceFactory?>(
          context,
          listen: false,
        );
        if (packs == null) rethrow;
        final allowed = await PackPermissionsDialog.show(
          context,
          missing: missing,
          service: packs(),
          allowLabel: 'Allow all and run',
        );
        if (!allowed) rethrow;
      }
    }
  }

  // Called for pipelines with no descriptors (AC-005).
  Future<void> _triggerImmediate() async {
    // REQ-UI-102 AC-5: captured before any awaited call closes this panel --
    // the context may unmount after `_closeAfterLaunch` pops the route.
    final pageController = _readPageController();
    try {
      final runId = await _startAskingForPermissions(const {});
      if (!mounted) return;
      _handleLaunchSucceeded(runId, pageController);
    } on PipelineLauncherApiException catch (e) {
      if (mounted) {
        setState(() {
          _scanError = 'Could not launch this pipeline.';
          _scanErrorDetails = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _scanError = 'Could not launch this pipeline.';
          _scanErrorDetails = e;
        });
      }
    }
  }

  // REQ-UI-102 AC-5: reads the `WorkbenchPageController` before a launch may
  // pop this panel's route -- the panel is also hosted by
  // `Dialog.fullscreen` routes pushed from the root navigator, where the
  // provider may not be reachable via `context.read` after the pop. Falls
  // back to the explicit `widget.pageController` override when the provider
  // lookup fails.
  WorkbenchPageController? _readPageController() {
    try {
      return context.read<WorkbenchPageController>();
    } on ProviderNotFoundException {
      return widget.pageController;
    }
  }

  // REQ-UI-102 AC-5: the reply's `run_id` (verified present at
  // `server/artalized_server/api.py` `_handle_trigger_pipeline`) seeds the
  // monitor page this opens on a successful launch, reusing the shared
  // `openRunMonitorPage` construction site. When the reply omits it (an
  // older server), the panel stays open with a visible notice instead of
  // silently closing onto nothing.
  void _handleLaunchSucceeded(
    String? runId,
    WorkbenchPageController? pageController,
  ) {
    if (runId == null) {
      setState(() => _runIdMissing = true);
      return;
    }
    // REQ-BUG-013 AC-007: record the id in the launched-run registry (before
    // the pop below, while this context can still read it) so the `finished`
    // toast is scoped to runs this client launched.
    context.read<LaunchedRunsRegistry>().record(runId);
    // Close this panel's own route BEFORE opening the monitor page.
    // `openRunMonitorPage` can synchronously trigger a compact-shell listener
    // that pushes a second detail route onto the same nested Navigator this
    // panel's `Navigator.of(context).pop()` targets (`CompactContentHost`
    // hosts at most one detail route at a time; see its own doc comment).
    // Popping first ensures that pop closes this panel's route rather than
    // the just-pushed monitor route -- the inverted order left the pop
    // targeting the wrong (topmost) route, closing the monitor page instead
    // and leaving this panel stuck mid-submit.
    _closeAfterLaunch(true);
    if (pageController != null) {
      openRunMonitorPage(pageController, pipeline: widget.pipeline, runId: runId);
    }
  }

  // REQ-UI-086: the shared close path for the Cancel button (called
  // with [launched] left `false`). Embedded (docked panel) mode calls the
  // injected [PipelineLauncherScreen.onLaunched] callback -- the panel is
  // not a pushed route, so `Navigator.pop` would pop the enclosing
  // workbench route. The standalone (`Dialog.fullscreen`/hosted) path pops
  // the route with [launched] as the result -- REQ-UI-093 task-05: the
  // compact shell's `CompactContentHost.openDetail` reads that value to
  // tell a successful trigger apart from a cancel, without knowing
  // anything about this screen specifically.
  void _closeAfterLaunch([bool launched = false]) {
    if (widget.embedded) {
      widget.onLaunched?.call();
    } else {
      Navigator.of(context).pop(launched);
    }
  }

  Future<void> _submit() async {
    final descriptors = _descriptors;
    if (descriptors == null) return;

    // AC-009: client-side validation before triggering.
    final errors = _validate(descriptors, _values);
    if (errors.isNotEmpty) {
      setState(() {
        _validationErrors
          ..clear()
          ..addAll(errors);
      });
      return;
    }

    // Build unified inputs map (AC-004).
    final inputs = <String, String>{};
    for (final d in descriptors) {
      if (d.isDynamic) continue;
      final raw = _values[d.inputId] ?? '';
      if (d.type == InputType.boolean) {
        inputs[d.inputId] = raw.isEmpty ? 'false' : raw;
      } else if (raw.trim().isNotEmpty) {
        inputs[d.inputId] = raw.trim();
      }
    }

    // AC-006: persist for next launch.
    final toSave = <String, String>{};
    for (final d in descriptors) {
      if (d.isDynamic) continue;
      final v = _values[d.inputId] ?? '';
      if (v.isNotEmpty) toSave[d.inputId] = v;
    }
    await _prefs.save(widget.project.id, widget.pipeline.id, toSave);

    if (!mounted) return;
    setState(() {
      _isSubmitting = true;
      _submitError = null;
      _validationErrors.clear();
    });

    // REQ-UI-102 AC-5: captured before the launch may pop this panel's route.
    final pageController = _readPageController();
    try {
      final runId = await _startAskingForPermissions(inputs);
      if (!mounted) return;
      _handleLaunchSucceeded(runId, pageController);
    } on PipelineLauncherApiException catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _submitError = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _submitError = e.toString();
        });
      }
    }
  }

  // REQ-UI-102 AC-4: the single source of truth for why Launch run is
  // disabled -- null once every required field is filled. Returns the
  // FIRST missing required descriptor's reason, so the message names one
  // concrete field to fill rather than a generic "some fields are empty".
  // Complementary to [_validate], which covers type/range/choice validity on
  // values the user did enter; removing either would either drop the
  // number-range/invalid-choice messages or leave the button live to answer
  // a click with an error, which AC-004 forbids.
  String? get _launchDisabledReason {
    final descriptors = _descriptors;
    if (descriptors == null) return 'Loading pipeline inputs';
    for (final d in descriptors) {
      if (d.isDynamic || !d.isRequired) continue;
      if ((_values[d.inputId] ?? '').trim().isEmpty) {
        final label = d.label.isNotEmpty ? d.label : d.inputId;
        return 'Fill in $label to launch';
      }
    }
    return null;
  }

  // REQ-UI-102 AC-5: once a launch succeeded but its run id could not be
  // opened, keep the submit button disabled for this panel instance -- the
  // run already started, so a retry would double-launch it.
  bool get _canLaunch =>
      !_runIdMissing && _launchDisabledReason == null && _descriptors != null;

  // REQ-UI-086 AC-004: Ctrl+Enter / Cmd+Enter submit the form from the docked
  // panel, mirroring the Run button's own guard.
  void _submitIfReady() {
    if (_canLaunch && !_isSubmitting) {
      _submit();
    }
  }

  // Returns a map of inputId → error message for any failing validation rules.
  Map<String, String> _validate(
    List<InputDescriptor> descriptors,
    Map<String, String> values,
  ) {
    final errors = <String, String>{};
    for (final d in descriptors) {
      if (d.isDynamic) continue;
      final raw = values[d.inputId] ?? '';
      if (d.isRequired && raw.trim().isEmpty) {
        errors[d.inputId] = 'Required';
        continue;
      }
      if (raw.trim().isNotEmpty) {
        switch (d.type) {
          case InputType.number:
            final n = double.tryParse(raw.trim());
            if (n == null) {
              errors[d.inputId] = 'Must be a number';
            } else if (d.min != null && n < d.min!) {
              errors[d.inputId] = 'Must be ≥ ${d.min}';
            } else if (d.max != null && n > d.max!) {
              errors[d.inputId] = 'Must be ≤ ${d.max}';
            }
          case InputType.choice:
            if (d.choices.isNotEmpty && !d.choices.contains(raw)) {
              errors[d.inputId] = 'Invalid choice';
            }
          default:
            break;
        }
      }
    }
    return errors;
  }

  @override
  Widget build(BuildContext context) {
    // AC-004 does not apply here: Ctrl+Enter submitting a form while a
    // field inside that same form has focus is the whole point of the
    // shortcut (the same reasoning as `node_thread_view.dart`'s own
    // local Ctrl+Enter binding, which this mirrors) -- so no
    // `isTextFieldFocused()` suppression check.
    if (widget.embedded) {
      return CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              _submitIfReady,
          const SingleActivator(LogicalKeyboardKey.enter, meta: true):
              _submitIfReady,
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _buildBody()),
            if (_descriptors != null && _scanError == null) _buildActions(),
          ],
        ),
      );
    }
    // REQ-UI-088 AC-001: the OS window title tracks the open project, so this
    // screen scopes it even though it renders as a `Dialog.fullscreen` body.
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: widget.project.name,
      child: Shortcuts(
        shortcuts: AppShortcuts.launcherActivatorMap,
        child: Actions(
          actions: <Type, Action<Intent>>{
            AppShortcutIntent: CallbackAction<AppShortcutIntent>(
              onInvoke: (intent) {
                _onShortcut(intent.actionId);
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            // REQ-UI-091 AC 3: no screen-level `AppBar` (dropped rather than
            // relocated -- this is a `Dialog.fullscreen` body, not a tab, so
            // there is no breadcrumb to lean on, and an `AppBar` here would
            // still draw the automatic back arrow the milestone disallows).
            // The title becomes a plain heading above the form instead.
            child: Scaffold(
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      0,
                    ),
                    child: Text(
                      'Launch ${widget.pipeline.name}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Expanded(child: _buildBody()),
                ],
              ),
              bottomNavigationBar: _descriptors != null && _scanError == null
                  ? _buildActions()
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  // REQ-UI-085 AC-003: the launcher's own two shortcuts -- bound locally
  // (see `AppShortcuts`'s doc comment for why), not through the shell
  // registry, but driving the exact same `_submit`/pop the Run/Cancel
  // buttons do. Mirrors the button guards exactly: submit respects
  // REQ-UI-086's `_canLaunch` gate, cancel goes through `_closeAfterLaunch`
  // so the docked-panel embedded case (not reachable from this non-embedded
  // branch, but kept symmetric with `_submitIfReady`) never mis-pops.
  void _onShortcut(String actionId) {
    if (actionId == AppShortcuts.launcher.submit.id) {
      if (_canLaunch && !_isSubmitting) unawaited(_submit());
      return;
    }
    if (actionId == AppShortcuts.launcher.cancel.id) {
      if (!_isSubmitting) _closeAfterLaunch();
    }
  }

  Widget _buildBody() {
    if (_scanError != null) {
      return Center(
        key: PipelineLauncherScreen.errorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: ErrorNotice(
            message: _scanError!,
            onRetry: _loadScan,
            details: _scanErrorDetails,
          ),
        ),
      );
    }

    if (_descriptors == null) {
      return const Center(
        key: PipelineLauncherScreen.loadingKey,
        child: CircularProgressIndicator(),
      );
    }

    final staticDescs = _descriptors!.where((d) => !d.isDynamic).toList();
    final dynamicDescs = _descriptors!.where((d) => d.isDynamic).toList();

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        // REQ-UI-102 AC-4: the binding-profile situation is always visible --
        // a dropdown when a genuine choice exists, otherwise a read-only
        // display of the single/declared profile -- rather than only
        // appearing once a second profile happens to resolve.
        if (_bindingProfiles.isNotEmpty || _selectedBindingProfile != null) ...[
          _bindingProfiles.length >= 2
              ? _buildBindingProfileSelector()
              : _buildBindingProfileDisplay(),
          const SizedBox(height: AppSpacing.lg),
        ],
        // bug-001: the no-input pipeline reaches this screen only to make the
        // binding-profile choice, so say why the form is otherwise empty.
        if (staticDescs.isEmpty && dynamicDescs.isEmpty)
          Text(
            'This pipeline declares no pre-launch inputs.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        if (staticDescs.isNotEmpty) ...[
          Text(
            'Pipeline inputs',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final d in staticDescs)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.lg),
              child: _buildInputField(d),
            ),
        ],
        // REQ-UI-086 AC-003: the dynamic descriptors render as their own
        // visible group beneath the static inputs, not merely appended after
        // them.
        if (dynamicDescs.isNotEmpty) ...[
          Text(
            'Dynamic values',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final d in dynamicDescs)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _DynamicDescriptorRow(descriptor: d),
            ),
        ],
        if (_submitError != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            _submitError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        if (_runIdMissing) ...[
          const SizedBox(height: 8),
          Text(
            'The run started, but the server did not return its run id, so '
            'it cannot be opened here. Find it under Runs.',
            key: PipelineLauncherScreen.runIdMissingKey,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  // REQ-UI-064 AC-001: the binding-profile selector. Selection is per-run
  // state only (never persisted, never written back to the pipeline YAML).
  Widget _buildBindingProfileSelector() {
    return DropdownButtonFormField<String>(
      key: PipelineLauncherScreen.bindingProfileSelectorKey,
      // ignore: deprecated_member_use
      value: _selectedBindingProfile,
      decoration: const InputDecoration(
        labelText: 'Binding profile',
        border: OutlineInputBorder(),
      ),
      items: _bindingProfiles
          .map(
            (p) => DropdownMenuItem<String>(
              value: p,
              child: Text(_bindingProfileLabel(p)),
            ),
          )
          .toList(),
      onChanged: (v) => setState(() => _selectedBindingProfile = v),
    );
  }

  // REQ-UI-102 AC-4: read-only counterpart to the dropdown, shown when only
  // one profile resolves (or none, falling back to "Pipeline default") --
  // the override is stated up front either way.
  Widget _buildBindingProfileDisplay() {
    final label = _selectedBindingProfile == null
        ? 'Pipeline default'
        : _bindingProfileLabel(_selectedBindingProfile!);
    return InputDecorator(
      key: PipelineLauncherScreen.bindingProfileDisplayKey,
      decoration: const InputDecoration(
        labelText: 'Binding profile',
        border: OutlineInputBorder(),
      ),
      child: Text(label),
    );
  }

  Widget _buildInputField(InputDescriptor d) {
    final error = _validationErrors[d.inputId];
    switch (d.type) {
      case InputType.choice:
        return _ChoiceField(
          descriptor: d,
          selectedValue: _values[d.inputId],
          error: error,
          onChanged: (v) => setState(() {
            _values[d.inputId] = v ?? '';
            _validationErrors.remove(d.inputId);
          }),
        );
      case InputType.boolean:
        return _BooleanField(
          descriptor: d,
          value: _values[d.inputId] == 'true',
          onChanged: (v) => setState(() {
            _values[d.inputId] = v ? 'true' : 'false';
          }),
        );
      case InputType.number:
        return _NumberField(
          descriptor: d,
          initialValue: _values[d.inputId] ?? '',
          error: error,
          onChanged: (v) => setState(() {
            _values[d.inputId] = v;
            _validationErrors.remove(d.inputId);
          }),
        );
      case InputType.branch:
        return _BranchField(
          descriptor: d,
          initialValue: _values[d.inputId] ?? '',
          options: _branches,
          error: error,
          onChanged: (v) => setState(() {
            _values[d.inputId] = v;
            _validationErrors.remove(d.inputId);
          }),
        );
      case InputType.text:
      case InputType.unknown:
        return _TextField(
          descriptor: d,
          initialValue: _values[d.inputId] ?? '',
          error: error,
          onChanged: (v) => setState(() {
            _values[d.inputId] = v;
            _validationErrors.remove(d.inputId);
          }),
        );
    }
  }

  Widget _buildActions() {
    // REQ-UI-102 AC-4: the disabled reason is visible text, not only a
    // tooltip -- a disabled button with no on-screen explanation left the
    // supervisor guessing what was missing.
    final disabledReason = _isSubmitting ? null : _launchDisabledReason;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          children: [
            Tooltip(
              message:
                  AppTooltips.hinted(
                  'Close without launching',
                  AppShortcuts.launcher.cancel.displayLabel,
                ),
              child: TextButton(
                key: PipelineLauncherScreen.cancelButtonKey,
                onPressed: _isSubmitting ? null : _closeAfterLaunch,
                child: const Text('Cancel'),
              ),
            ),
            if (disabledReason != null)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.md),
                  child: Text(
                    disabledReason,
                    key: PipelineLauncherScreen.launchDisabledReasonKey,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              const Spacer(),
            Tooltip(
              message: disabledReason ??
                  runActionsBlockedMessage(context) ??
                  AppTooltips.hinted(
                  'Launch this pipeline',
                  AppShortcuts.launcher.submit.displayLabel,
                ),
              child: FilledButton.icon(
                key: PipelineLauncherScreen.submitButtonKey,
                onPressed: _isSubmitting || !_canLaunch || !runActionsAllowed(context)
                    ? null
                    : _submit,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow),
                label: const Text('Launch run'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextField extends StatefulWidget {
  const _TextField({
    required this.descriptor,
    required this.initialValue,
    required this.onChanged,
    this.error,
  });

  final InputDescriptor descriptor;
  final String initialValue;
  final ValueChanged<String> onChanged;
  final String? error;

  @override
  State<_TextField> createState() => _TextFieldState();
}

class _TextFieldState extends State<_TextField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: PipelineLauncherScreen.fieldKey(widget.descriptor.inputId),
      controller: _controller,
      decoration: InputDecoration(
        labelText: _fieldLabel(widget.descriptor),
        border: const OutlineInputBorder(),
        error: widget.error == null
            ? null
            : Text(
                widget.error!,
                key: PipelineLauncherScreen.validationErrorKey(
                  widget.descriptor.inputId,
                ),
              ),
      ),
      onChanged: widget.onChanged,
    );
  }
}

class _NumberField extends StatefulWidget {
  const _NumberField({
    required this.descriptor,
    required this.initialValue,
    required this.onChanged,
    this.error,
  });

  final InputDescriptor descriptor;
  final String initialValue;
  final ValueChanged<String> onChanged;
  final String? error;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: PipelineLauncherScreen.fieldKey(widget.descriptor.inputId),
      controller: _controller,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[-\d.]'))],
      decoration: InputDecoration(
        labelText: _fieldLabel(widget.descriptor),
        border: const OutlineInputBorder(),
        error: widget.error == null
            ? null
            : Text(
                widget.error!,
                key: PipelineLauncherScreen.validationErrorKey(
                  widget.descriptor.inputId,
                ),
              ),
      ),
      onChanged: widget.onChanged,
    );
  }
}

// Branch picker (InputType.branch): a type-to-filter autocomplete backed by the
// workspace's local branches. Free text is allowed — a branch name not in the
// list (e.g. one that exists only on the remote) is still accepted — so the
// field degrades to a plain text input when [options] is empty.
class _BranchField extends StatelessWidget {
  const _BranchField({
    required this.descriptor,
    required this.initialValue,
    required this.options,
    required this.onChanged,
    this.error,
  });

  final InputDescriptor descriptor;
  final String initialValue;
  final List<String> options;
  final ValueChanged<String> onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: initialValue),
      optionsBuilder: (TextEditingValue value) {
        final query = value.text.trim().toLowerCase();
        if (query.isEmpty) return options;
        return options.where((o) => o.toLowerCase().contains(query));
      },
      onSelected: onChanged,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          key: PipelineLauncherScreen.fieldKey(descriptor.inputId),
          controller: controller,
          focusNode: focusNode,
          decoration: InputDecoration(
            labelText: _fieldLabel(descriptor),
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.account_tree_outlined),
            helperText: options.isEmpty
                ? 'Type a branch name'
                : 'Type to filter local branches',
            error: error == null
                ? null
                : Text(
                    error!,
                    key: PipelineLauncherScreen.validationErrorKey(
                      descriptor.inputId,
                    ),
                  ),
          ),
          // Capture free text too, not only option selection, so a branch that
          // is not in the list is still submitted.
          onChanged: onChanged,
        );
      },
    );
  }
}

class _ChoiceField extends StatefulWidget {
  const _ChoiceField({
    required this.descriptor,
    required this.onChanged,
    this.selectedValue,
    this.error,
  });

  final InputDescriptor descriptor;
  final String? selectedValue;
  final ValueChanged<String?> onChanged;
  final String? error;

  @override
  State<_ChoiceField> createState() => _ChoiceFieldState();
}

class _ChoiceFieldState extends State<_ChoiceField> {
  String? _selected;

  @override
  void initState() {
    super.initState();
    final v = widget.selectedValue;
    _selected =
        (v != null && v.isNotEmpty && widget.descriptor.choices.contains(v))
        ? v
        : null;
  }

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      key: PipelineLauncherScreen.fieldKey(widget.descriptor.inputId),
      // ignore: deprecated_member_use
      value: _selected,
      // REQ-UI-086 AC-003: a required choice with no declared default shows a
      // non-selectable placeholder instead of a skip option -- `hint` renders
      // only while `value == null` and never enters the dropdown menu, unlike
      // a disabled `DropdownMenuItem` (still an item, still occupies a row).
      // It is a no-op whenever an item does match the current value (a
      // default preselected it, or the user already picked one), so it is
      // safe to set unconditionally.
      hint: Text('Select a ${widget.descriptor.label}'),
      decoration: InputDecoration(
        labelText: _fieldLabel(widget.descriptor),
        border: const OutlineInputBorder(),
        error: widget.error == null
            ? null
            : Text(
                widget.error!,
                key: PipelineLauncherScreen.validationErrorKey(
                  widget.descriptor.inputId,
                ),
              ),
      ),
      items: [
        // bug-003: only offer the skip sentinel for an OPTIONAL input with no
        // declared default. When a default is declared it is preselected (so
        // omitting the input would just re-apply that same value); a bare
        // '— skip —' alongside an identical explicit pick is redundant and
        // confusing, so it is dropped. A REQUIRED choice never offers skip
        // either way -- see the `hint` above for what it shows instead.
        if (!widget.descriptor.isRequired && !widget.descriptor.hasDefault)
          const DropdownMenuItem<String>(value: null, child: Text('— skip —')),
        ...widget.descriptor.choices.map(
          (c) => DropdownMenuItem<String>(value: c, child: Text(c)),
        ),
      ],
      onChanged: (v) {
        setState(() => _selected = v);
        widget.onChanged(v);
      },
    );
  }
}

class _BooleanField extends StatelessWidget {
  const _BooleanField({
    required this.descriptor,
    required this.value,
    required this.onChanged,
  });

  final InputDescriptor descriptor;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // REQ-UI-086: the docked launch panel paints its own colored background
    // (`LaunchPanel`'s outer `DecoratedBox`) directly above this field in the
    // tree. `CheckboxListTile` paints its background/ink splashes on the
    // nearest `Material` ancestor, and a colored `DecoratedBox` closer than
    // that ancestor hides them -- wrapping in a transparent `Material` here
    // gives it one of its own, regardless of what an embedding surface paints
    // behind it.
    return Material(
      type: MaterialType.transparency,
      child: CheckboxListTile(
        key: PipelineLauncherScreen.fieldKey(descriptor.inputId),
        title: Text(_fieldLabel(descriptor)),
        value: value,
        onChanged: (v) => onChanged(v ?? false),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
      ),
    );
  }
}

// Informational row for dynamic descriptors (AC-003).
class _DynamicDescriptorRow extends StatelessWidget {
  const _DynamicDescriptorRow({required this.descriptor});

  final InputDescriptor descriptor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Card(
      key: PipelineLauncherScreen.dynamicRowKey(descriptor.inputId),
      color: tokens.colors.surface,
      margin: EdgeInsets.zero,
      child: ListTile(
        // accent: informational (dynamic descriptor note), not a selection.
        leading: Icon(Icons.flash_on, color: tokens.colors.textMuted),
        title: Text(descriptor.label),
        subtitle: const Text('(dynamic — set at runtime)'),
      ),
    );
  }
}
