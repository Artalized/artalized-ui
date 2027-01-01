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
import 'package:provider/provider.dart';

import '../copy/copy_format.dart';
import '../models/pack.dart';
import '../models/project.dart';
import '../packs/packs_api_service.dart';
import '../packs/packs_controller.dart';
import '../pipelines/pipeline_overview_controller.dart';
import '../widgets/error_notice.dart';
import '../window/window_title.dart';
import '../theme/app_icons.dart';
import '../theme/app_tokens.dart';

/// Lists, installs and removes the workflow packs of one project.
///
/// Two labelled sections split what the project has installed from what it
/// can install (REQ-UI-123): each Available row carries its own Install
/// action, only an Installed row can be removed, and one search field filters
/// both sections, which build only the rows on screen so a catalogue of
/// thousands of packs stays usable.
class PacksScreen extends StatefulWidget {
  const PacksScreen({super.key, required this.project, this.controller});

  final Project project;

  /// Override for tests; production path constructs a controller from the
  /// injected [PacksApiServiceFactory].
  final PacksController? controller;

  static const loadingKey = Key('packs-loading');
  static const errorKey = Key('packs-error');
  static const packListKey = Key('packs-list');
  static const searchFieldKey = Key('packs-search-field');
  static const installedHeadingKey = Key('packs-installed-heading');
  static const availableHeadingKey = Key('packs-available-heading');
  static const installedEmptyKey = Key('packs-installed-empty');
  static const availableEmptyKey = Key('packs-available-empty');
  static const installedTileKey = Key('packs-installed-tile');
  static const availableTileKey = Key('packs-available-tile');
  static const installPackButtonKey = Key('packs-install-button');
  static const installThirdPartyButtonKey = Key('packs-install-third-party');
  static const removePackButtonKey = Key('packs-remove-button');
  static const thirdPartyNameFieldKey = Key('packs-third-party-name-field');
  static const thirdPartyKindArtifactKey = Key(
    'packs-third-party-kind-artifact',
  );
  static const thirdPartyKindGitKey = Key('packs-third-party-kind-git');
  static const thirdPartyOriginFieldKey = Key('packs-third-party-origin-field');
  static const thirdPartySha256FieldKey = Key('packs-third-party-sha256-field');
  static const thirdPartyGitFieldKey = Key('packs-third-party-git-field');
  static const thirdPartyRefFieldKey = Key('packs-third-party-ref-field');
  static const thirdPartyInstallConfirmKey = Key(
    'packs-third-party-install-confirm',
  );
  static const thirdPartyErrorKey = Key('packs-third-party-error');
  static Key claudeLoginSwitchKey(String pack) =>
      Key('packs-claude-login-$pack');
  static Key permissionSwitchKey(String pack, String capability) =>
      Key('packs-permission-$pack-$capability');
  static Key notUsableKey(String pack) => Key('packs-not-usable-$pack');
  static Key reviewPermissionsKey(String pack) =>
      Key('packs-review-permissions-$pack');
  static const removeConfirmKey = Key('packs-remove-confirm');
  static const removeConfirmPipelinesKey = Key(
    'packs-remove-confirm-pipelines',
  );
  static const vendoredBadgeKey = Key('packs-vendored-badge');
  static const generatedBadgeKey = Key('packs-generated-badge');
  static const generationErrorKey = Key('packs-generation-error');
  static const refusedBadgeKey = Key('packs-refused-badge');
  static const refusalReasonKey = Key('packs-refusal-reason');
  static const refusalRemedyKey = Key('packs-refusal-remedy');
  static Key pipelineReadinessRowKey(String pack, String pipeline) =>
      Key('packs-pipeline-readiness-$pack-$pipeline');
  static const publisherVerifiedBadgeKey = Key(
    'packs-publisher-verified-badge',
  );
  static const publisherUnsignedBadgeKey = Key(
    'packs-publisher-unsigned-badge',
  );
  static const publisherFirstPartyBadgeKey = Key(
    'packs-publisher-first-party-badge',
  );
  static const thirdPartyPublisherFieldKey = Key(
    'packs-third-party-publisher-field',
  );
  static const thirdPartySignatureFieldKey = Key(
    'packs-third-party-signature-field',
  );

  @override
  State<PacksScreen> createState() => _PacksScreenState();
}

class _PacksScreenState extends State<PacksScreen> {
  late final PacksController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      _controller = widget.controller!;
      _ownsController = false;
    } else {
      final api = context.read<PacksApiServiceFactory>()();
      _controller = PacksController(
        api,
        projectId: widget.project.id,
        workspacePath: widget.project.workspacePath,
      );
      _ownsController = true;
    }
    // Installing or removing a pack changes which pipelines the project has
    // registered; the shell's pipeline list re-fetches itself rather than
    // waiting for a project switch. Absent outside the shell (a bare screen).
    final overview = Provider.of<PipelineOverviewController?>(
      context,
      listen: false,
    );
    if (overview != null) {
      _controller.onPipelinesChanged ??= overview.refreshPipelines;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.load();
    });
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ProjectTitleScope(
      controller: readWindowTitleController(context),
      projectName: widget.project.name,
      child: ChangeNotifierProvider<PacksController>.value(
        value: _controller,
        // REQ-UI-082 AC-005: no AppBar -- this is now only ever a page body,
        // and its title was the only thing the AppBar carried. REQ-UI-123: no
        // floating add button either; installing starts from an Available
        // row or the labelled third-party action in that section.
        child: const Scaffold(body: _PacksBody()),
      ),
    );
  }
}

Future<void> _showInstallThirdPartyDialog(
  BuildContext context,
  PacksController controller,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final result = await showDialog<PackInstallResult>(
    context: context,
    builder: (_) => ChangeNotifierProvider<PacksController>.value(
      value: controller,
      child: const _InstallThirdPartyDialog(),
    ),
  );
  if (result != null) await _askForPermissions(navigator, controller, result);
}

/// Asks right after an install for what the new packs need. Takes the navigator
/// because the row that started the install is gone by then.
Future<void> _askForPermissions(
  NavigatorState navigator,
  PacksController controller,
  PackInstallResult result,
) async {
  for (final missing in result.missingPermissions) {
    if (!navigator.mounted) return;
    await controller.askForPermissions(navigator.context, missing);
  }
}

class _PacksBody extends StatelessWidget {
  const _PacksBody();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PacksController>();
    if (controller.isLoading && !controller.hasLoaded) {
      return const Center(
        key: PacksScreen.loadingKey,
        child: CircularProgressIndicator(),
      );
    }
    if (controller.error != null) {
      return Center(
        key: PacksScreen.errorKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: ErrorNotice(
            message: 'Could not load packs.',
            onRetry: () => unawaited(controller.load()),
            details: controller.error,
          ),
        ),
      );
    }
    final installed = controller.installedPacks;
    final available = controller.availablePacks;
    final searching = controller.query.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PacksSearchField(),
        // Each section is a lazy sliver list: only the rows within (or just
        // past) the viewport are built, however many packs are available.
        Expanded(
          child: CustomScrollView(
            key: PacksScreen.packListKey,
            slivers: [
              SliverToBoxAdapter(
                child: _SectionHeading(
                  headingKey: PacksScreen.installedHeadingKey,
                  label: 'Installed',
                  count: installed.length,
                ),
              ),
              if (installed.isEmpty)
                SliverToBoxAdapter(
                  child: _SectionEmpty(
                    key: PacksScreen.installedEmptyKey,
                    message: searching
                        ? 'No installed pack matches the search.'
                        : 'No packs installed in this project yet.',
                  ),
                )
              else
                SliverList.builder(
                  itemCount: installed.length,
                  itemBuilder: (context, index) => _PackTile(
                    pack: installed[index],
                    readiness:
                        controller.readinessByPack[installed[index].name] ??
                        const [],
                  ),
                ),
              SliverToBoxAdapter(
                child: _SectionHeading(
                  headingKey: PacksScreen.availableHeadingKey,
                  label: 'Available',
                  count: available.length,
                  action: TextButton.icon(
                    key: PacksScreen.installThirdPartyButtonKey,
                    icon: const Icon(Icons.link),
                    label: const Text('Install third-party pack'),
                    onPressed: () =>
                        _showInstallThirdPartyDialog(context, controller),
                  ),
                ),
              ),
              if (available.isEmpty)
                SliverToBoxAdapter(
                  child: _SectionEmpty(
                    key: PacksScreen.availableEmptyKey,
                    message: searching
                        ? 'No available pack matches the search.'
                        : 'Every pack this project can install is installed.',
                  ),
                )
              else
                SliverList.builder(
                  itemCount: available.length,
                  itemBuilder: (context, index) => _AvailablePackTile(
                    pack: available[index],
                    installing: controller.installingPacks.contains(
                      available[index].name,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The one search field both sections answer to. It keeps its own text
/// controller so a rebuild of the screen never resets what the user typed.
class _PacksSearchField extends StatefulWidget {
  const _PacksSearchField();

  @override
  State<_PacksSearchField> createState() => _PacksSearchFieldState();
}

class _PacksSearchFieldState extends State<_PacksSearchField> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(
      text: context.read<PacksController>().query,
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: TextField(
        key: PacksScreen.searchFieldKey,
        controller: _textController,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Search packs by name or description',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (value) => context.read<PacksController>().setQuery(value),
      ),
    );
  }
}

/// A section's label with the number of entries currently shown in it, and
/// optionally the section's own action beside it.
class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.headingKey,
    required this.label,
    required this.count,
    this.action,
  });

  final Key headingKey;
  final String label;
  final int count;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: AppSpacing.xs,
        children: [
          Semantics(
            header: true,
            child: Text(
              '$label ($count)',
              key: headingKey,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _SectionEmpty extends StatelessWidget {
  const _SectionEmpty({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Text(message),
    );
  }
}

/// The pack's own revision, the platform range it runs on when declared, and
/// -- when the pack ships at least one pipeline -- how many of them are
/// registered (REQ-BUG-008). A pack shipping zero pipelines (a contract- or
/// node-only pack) never sprouts a confusing "0 of 0" here.
///
/// The revision and platform-range facts are distinct and neither stands in
/// for the other: a workspace asking "which revision do I hold" is answered
/// by the version alone.
String _packSubtitle(PackSummary pack) {
  final version = 'Version: ${pack.version ?? '—'}';
  final supported = pack.supportedArtalizedVersion;
  final identity = supported == null
      ? version
      : '$version  ·  Artalized $supported';
  if (pack.pipelinesShipped == 0) {
    return identity;
  }
  return '$identity  ·  ${pack.pipelinesRegistered} of '
      '${pack.pipelinesShipped} pipelines registered';
}

/// The identity line of an Available row: the pack's revision, the platform
/// range it runs on, and how many pipelines installing it registers.
String _availableSubtitle(PackSummary pack) {
  final version = 'Version: ${pack.version ?? '—'}';
  final supported = pack.supportedArtalizedVersion;
  final identity = supported == null
      ? version
      : '$version  ·  Artalized $supported';
  if (pack.pipelinesShipped == 0) {
    return identity;
  }
  final noun = pack.pipelinesShipped == 1 ? 'pipeline' : 'pipelines';
  return '$identity  ·  ${pack.pipelinesShipped} $noun';
}

/// Marks a vendored pack as modified wherever its identity is shown
/// (REQ-PLATFORM-037 AC-004), so it is never indistinguishable from the
/// pristine pack it was forked from.
class _VendoredBadge extends StatelessWidget {
  const _VendoredBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message:
          'Vendored: this pack was taken over from its origin and is now '
          'workspace-authored. Local edits will not be overwritten by an '
          'install.',
      child: Chip(
        label: const Text('Modified'),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      ),
    );
  }
}

/// Marks a pack an extension generates (REQ-PLATFORM-077), naming the
/// extension, so it is never mistaken for a pack an operator authored.
class _GeneratedBadge extends StatelessWidget {
  const _GeneratedBadge({super.key, required this.extension});

  final String? extension;

  @override
  Widget build(BuildContext context) {
    final label = extension == null ? 'Generated' : 'Generated by $extension';
    return Tooltip(
      message:
          'Generated: this pack is produced by an extension and cannot be '
          'edited or vendored here.',
      child: Chip(
        label: Text(label),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      ),
    );
  }
}

/// The generator's reason a generated pack could not be produced, verbatim.
/// Failed-status colours, never the accent: a failure is a problem state.
class _GenerationError extends StatelessWidget {
  const _GenerationError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final status = context.tokens.status;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          AppIcons.failed,
          size: AppTypeScale.label.fontSize,
          color: status.failed,
        ),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
          child: Text(message, style: TextStyle(color: status.failedText)),
        ),
      ],
    );
  }
}

/// Shows a pack's publisher-signature identity wherever it is shown
/// (REQ-SECURITY-005 AC-004): "Verified: `<publisher>`" for a signature
/// verified at install, "Unsigned" for a pack that carries no signature
/// (neither a passed nor a failed check -- an accepting workspace
/// legitimately admitted it), and "First-party" for a pack resolved from the
/// platform install (not a signature claim). Unsigned uses a neutral/muted
/// style -- not a success colour and not an error colour.
class _PublisherBadge extends StatelessWidget {
  const _PublisherBadge({required this.signature});

  final PackSignature signature;

  @override
  Widget build(BuildContext context) {
    switch (signature.status) {
      case PackSignatureStatus.verified:
        final name = signature.publisherName ?? signature.publisherId ?? '—';
        return Tooltip(
          message: 'Publisher: ${signature.publisherId ?? 'unknown'}',
          child: Chip(
            key: PacksScreen.publisherVerifiedBadgeKey,
            label: Text('Verified: $name'),
            avatar: Icon(
              Icons.verified_outlined,
              size: 16,
              color: context.tokens.status.succeeded,
            ),
            labelStyle: TextStyle(color: context.tokens.status.succeededText),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          ),
        );
      case PackSignatureStatus.firstParty:
        return Tooltip(
          message:
              'First-party: this pack resolves from the platform '
              'install, not a signature claim.',
          child: Chip(
            key: PacksScreen.publisherFirstPartyBadgeKey,
            label: const Text('First-party'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          ),
        );
      case PackSignatureStatus.unsigned:
        return Tooltip(
          message:
              'No publisher signature -- the author of this pack was '
              'not verified',
          child: Chip(
            key: PacksScreen.publisherUnsignedBadgeKey,
            label: const Text('Unsigned'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          ),
        );
    }
  }
}

class _PackTile extends StatefulWidget {
  const _PackTile({required this.pack, this.readiness = const []});

  final PackSummary pack;

  /// Startup readiness of this pack's pipelines (REQ-PLATFORM-075 AC 3);
  /// empty when the server reported none, in which case the tile is plain.
  final List<PipelineReadiness> readiness;

  @override
  State<_PackTile> createState() => _PackTileState();
}

class _PackTileState extends State<_PackTile> {
  bool _expanded = false;

  PackSummary get pack => widget.pack;

  int get _refusedCount =>
      widget.readiness.where((entry) => !entry.ready).length;

  @override
  Widget build(BuildContext context) {
    final hasReadiness = widget.readiness.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: PacksScreen.installedTileKey,
          leading: const Icon(Icons.widgets_outlined),
          onTap: hasReadiness
              ? () => setState(() => _expanded = !_expanded)
              : null,
          // REQ-UI-087 AC-001: a pack name (namespaced, e.g.
          // `artalized/a-long-pack-name`) is arbitrary-length text this row
          // does not own, and the badges beside it are fixed-width chips. A
          // `Wrap` lets the badges drop under the name at a narrow width
          // instead of pushing the row past its own bounded width.
          title: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              Text(pack.name),
              if (pack.vendored)
                _VendoredBadge(key: PacksScreen.vendoredBadgeKey),
              if (pack.isGenerated)
                _GeneratedBadge(
                  key: PacksScreen.generatedBadgeKey,
                  extension: pack.generatedBy,
                ),
              _PublisherBadge(signature: pack.signature),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pack.description != null) Text(pack.description!),
              Text(_packSubtitle(pack)),
              if (pack.generationError != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: _GenerationError(
                    key: PacksScreen.generationErrorKey,
                    message: pack.generationError!,
                  ),
                ),
              if (_refusedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: _RefusedBadge(
                    key: PacksScreen.refusedBadgeKey,
                    refusedCount: _refusedCount,
                    expanded: _expanded,
                  ),
                ),
              if (pack.permissions case final permissions?)
                _PackPermissions(pack: pack, permissions: permissions)
              else
                _ClaudeLoginSwitch(packName: pack.name),
            ],
          ),
          trailing: IconButton(
            key: PacksScreen.removePackButtonKey,
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Remove pack',
            onPressed: () => _confirmRemove(context, pack),
          ),
        ),
        if (_expanded && hasReadiness)
          _ReadinessDetails(readiness: widget.readiness),
      ],
    );
  }

  Future<void> _confirmRemove(BuildContext context, PackSummary pack) async {
    final controller = context.read<PacksController>();
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove pack'),
        content: _RemoveConfirmation(pack: pack, readiness: widget.readiness),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: PacksScreen.removeConfirmKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await controller.removePack(pack.name);
    } on PackApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// What the pack asks the owner for: a switch for each permission, and a way to
/// allow all of them while the pack cannot be used.
class _PackPermissions extends StatefulWidget {
  const _PackPermissions({required this.pack, required this.permissions});

  final PackSummary pack;
  final List<PackPermission> permissions;

  @override
  State<_PackPermissions> createState() => _PackPermissionsState();
}

class _PackPermissionsState extends State<_PackPermissions> {
  final Set<String> _changing = {};

  Future<void> _change(String capability, bool allowed) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _changing.add(capability));
    try {
      await context.read<PacksController>().setPermission(
        widget.pack.name,
        capability,
        allowed: allowed,
      );
    } catch (error) {
      final reason = error is PackApiException ? error.message : '$error';
      messenger.showSnackBar(SnackBar(content: Text(reason)));
    }
    if (mounted) setState(() => _changing.remove(capability));
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PacksController>();
    // Only the owner may read the grants, and only the owner may change them.
    final isOwner = controller.claudeLogin != null;
    final everyPack = controller.claudeLogin?.everyPack ?? false;
    final missing = [
      for (final permission in widget.permissions)
        if (!permission.granted) permission.capability,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.pack.usable)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                Text(
                  isOwner
                      ? 'Not usable until you allow what it needs.'
                      : 'Not usable until the owner of this server allows what '
                            'it needs.',
                  key: PacksScreen.notUsableKey(widget.pack.name),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                if (isOwner)
                  FilledButton.tonal(
                    key: PacksScreen.reviewPermissionsKey(widget.pack.name),
                    onPressed: () => controller.askForPermissions(
                      context,
                      MissingPackPermissions(
                        pack: widget.pack.name,
                        capabilities: missing,
                      ),
                    ),
                    child: const Text('Review and allow'),
                  ),
              ],
            ),
          ),
        if (isOwner)
          for (final permission in widget.permissions)
            Tooltip(
              message: PackPermission.explanationOf(permission.capability),
              child: MergeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      key: PacksScreen.permissionSwitchKey(
                        widget.pack.name,
                        permission.capability,
                      ),
                      value: permission.granted,
                      onChanged:
                          _changing.contains(permission.capability) ||
                              (everyPack &&
                                  permission.capability ==
                                      ClaudeLoginGrants.capability)
                          ? null
                          : (allowed) =>
                                _change(permission.capability, allowed),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: Text(
                        PackPermission.labelOf(permission.capability),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Lets the pack's AI steps use the Claude login of the server's computer, on a
/// server that does not say what a pack needs. Absent while the server has not said who may.
class _ClaudeLoginSwitch extends StatelessWidget {
  const _ClaudeLoginSwitch({required this.packName});

  final String packName;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<PacksController>();
    final grants = controller.claudeLogin;
    if (grants == null) return const SizedBox.shrink();
    final changing = controller.changingClaudeLogin.contains(packName);
    return Tooltip(
      message: grants.everyPack
          ? 'Every pack on this server may use the Claude login. To change '
                'that, run: artalized pack revoke --capability oauth_session'
          : 'Lets the AI steps of this pack use the Claude login of the '
                "server's computer. Without it, they need an API key.",
      child: MergeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(
              key: PacksScreen.claudeLoginSwitchKey(packName),
              value: grants.allows(packName),
              onChanged: grants.everyPack || changing
                  ? null
                  : (allowed) => _change(context, controller, allowed),
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                grants.everyPack
                    ? 'Use my Claude login (allowed for every pack)'
                    : 'Use my Claude login',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _change(
    BuildContext context,
    PacksController controller,
    bool allowed,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await controller.setClaudeLogin(packName, allowed: allowed);
    } catch (error) {
      final reason = error is PackApiException ? error.message : '$error';
      messenger.showSnackBar(SnackBar(content: Text(reason)));
    }
  }
}

/// The body of the remove confirmation: names the pipelines the removal
/// unregisters and says where the pack goes afterwards.
///
/// The pipelines are the pack's own, as the readiness listing names them; a
/// pack with no readiness data falls back to the registered count. Removal
/// retires them rather than deleting them, so their run history survives and
/// installing the pack again restores them.
class _RemoveConfirmation extends StatelessWidget {
  const _RemoveConfirmation({required this.pack, required this.readiness});

  final PackSummary pack;
  final List<PipelineReadiness> readiness;

  @override
  Widget build(BuildContext context) {
    final names = [for (final entry in readiness) entry.pipeline];
    final String pipelines;
    if (names.isNotEmpty) {
      final noun = names.length == 1 ? 'pipeline' : 'pipelines';
      pipelines =
          'Removing it unregisters ${names.length} $noun: ${names.join(', ')}. '
          'They leave the pipeline list but keep their run history, and '
          'installing the pack again restores them.';
    } else if (pack.pipelinesRegistered > 0) {
      final noun = pack.pipelinesRegistered == 1 ? 'pipeline' : 'pipelines';
      pipelines =
          'Removing it unregisters ${pack.pipelinesRegistered} registered '
          '$noun. They leave the pipeline list but keep their run history, '
          'and installing the pack again restores them.';
    } else {
      pipelines = 'It has no registered pipelines, so none are unregistered.';
    }
    final destination = pack.isFirstParty
        ? 'The pack ships with the platform, so it moves back to Available.'
        : 'The pack was installed into this project, so it is deleted from it.';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Remove "${pack.name}" from this project?'),
        const SizedBox(height: AppSpacing.sm),
        Text(pipelines, key: PacksScreen.removeConfirmPipelinesKey),
        const SizedBox(height: AppSpacing.sm),
        Text(destination),
      ],
    );
  }
}

/// One row of the Available section: the pack with its own Install action,
/// which registers the pack's pipelines and moves it to Installed.
class _AvailablePackTile extends StatelessWidget {
  const _AvailablePackTile({required this.pack, required this.installing});

  final PackSummary pack;
  final bool installing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: PacksScreen.availableTileKey,
      leading: const Icon(Icons.widgets_outlined),
      title: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          Text(pack.name),
          if (pack.vendored) _VendoredBadge(key: PacksScreen.vendoredBadgeKey),
          if (pack.isGenerated)
            _GeneratedBadge(
              key: PacksScreen.generatedBadgeKey,
              extension: pack.generatedBy,
            ),
          _PublisherBadge(signature: pack.signature),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pack.description != null) Text(pack.description!),
          Text(_availableSubtitle(pack)),
        ],
      ),
      trailing: FilledButton.tonal(
        key: PacksScreen.installPackButtonKey,
        onPressed: installing ? null : () => _install(context),
        child: installing
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Text('Install'),
      ),
    );
  }

  Future<void> _install(BuildContext context) async {
    final controller = context.read<PacksController>();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    try {
      final result = await controller.installBundled(pack.name);
      if (result.pipelineErrors.isNotEmpty) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${countLabel(result.pipelineErrors.length, 'pipeline')} of '
              '"${pack.name}" could not be registered.',
            ),
          ),
        );
      }
      await _askForPermissions(navigator, controller, result);
    } on PackApiException catch (e) {
      // The server's specific reason, verbatim.
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

/// Marks a pack with pipelines that would be refused at startup, wherever its
/// identity is shown (REQ-PLATFORM-075 AC 3). Failed-status colours, never the
/// accent: a refusal is a problem state, not an emphasis.
class _RefusedBadge extends StatelessWidget {
  const _RefusedBadge({
    super.key,
    required this.refusedCount,
    required this.expanded,
  });

  final int refusedCount;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final status = context.tokens.status;
    final noun = refusedCount == 1 ? 'pipeline' : 'pipelines';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          AppIcons.failed,
          size: AppTypeScale.label.fontSize,
          color: status.failed,
        ),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
          child: Text(
            '$refusedCount $noun would be refused',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: status.failedText),
          ),
        ),
        Icon(
          expanded ? Icons.expand_less : Icons.expand_more,
          size: AppSpacing.lg,
        ),
      ],
    );
  }
}

/// The expanded half of a pack tile: every pipeline of the pack, a ready one
/// unmarked and a refused one marked with its reasons and the action that
/// fixes each (REQ-PLATFORM-075 AC 3).
class _ReadinessDetails extends StatelessWidget {
  const _ReadinessDetails({required this.readiness});

  final List<PipelineReadiness> readiness;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.xxl + AppSpacing.lg,
        right: AppSpacing.lg,
        bottom: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in readiness)
            _PipelineReadinessRow(
              key: PacksScreen.pipelineReadinessRowKey(
                entry.pack,
                entry.pipeline,
              ),
              entry: entry,
            ),
        ],
      ),
    );
  }
}

class _PipelineReadinessRow extends StatelessWidget {
  const _PipelineReadinessRow({super.key, required this.entry});

  final PipelineReadiness entry;

  @override
  Widget build(BuildContext context) {
    final status = context.tokens.status;
    final children = <Widget>[
      Row(
        children: [
          if (!entry.ready) ...[
            Icon(
              AppIcons.failed,
              size: AppTypeScale.label.fontSize,
              color: status.failed,
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          Flexible(
            child: Text(entry.pipeline, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      if (!entry.ready)
        for (final issue in entry.issues) ...[
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              issue.reason,
              key: PacksScreen.refusalReasonKey,
              style: TextStyle(color: status.failedText),
            ),
          ),
          if (issue.remedy.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Text(
                'Fix: ${issue.remedy}',
                key: PacksScreen.refusalRemedyKey,
              ),
            ),
        ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

enum _ThirdPartyKind { artifact, git }

class _InstallThirdPartyDialog extends StatefulWidget {
  const _InstallThirdPartyDialog();

  @override
  State<_InstallThirdPartyDialog> createState() =>
      _InstallThirdPartyDialogState();
}

class _InstallThirdPartyDialogState extends State<_InstallThirdPartyDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _originController = TextEditingController();
  final _sha256Controller = TextEditingController();
  final _gitController = TextEditingController();
  final _refController = TextEditingController();
  final _publisherController = TextEditingController();
  final _signatureController = TextEditingController();
  _ThirdPartyKind _kind = _ThirdPartyKind.artifact;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _originController.dispose();
    _sha256Controller.dispose();
    _gitController.dispose();
    _refController.dispose();
    _publisherController.dispose();
    _signatureController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Install a third-party pack'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                key: PacksScreen.thirdPartyNameFieldKey,
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'Pack name'),
                validator: _requiredValidator,
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: RadioListTile<_ThirdPartyKind>(
                      key: PacksScreen.thirdPartyKindArtifactKey,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Artifact (HTTPS + sha256)'),
                      value: _ThirdPartyKind.artifact,
                      groupValue: _kind,
                      onChanged: (value) =>
                          setState(() => _kind = value ?? _kind),
                    ),
                  ),
                ],
              ),
              RadioListTile<_ThirdPartyKind>(
                key: PacksScreen.thirdPartyKindGitKey,
                contentPadding: EdgeInsets.zero,
                title: const Text('Git (URL + pinned ref)'),
                value: _ThirdPartyKind.git,
                groupValue: _kind,
                onChanged: (value) => setState(() => _kind = value ?? _kind),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (_kind == _ThirdPartyKind.artifact) ...[
                TextFormField(
                  key: PacksScreen.thirdPartyOriginFieldKey,
                  controller: _originController,
                  decoration: const InputDecoration(
                    labelText: 'HTTPS artifact origin',
                    hintText: 'https://packs.example.com/pack-1.0.0.tar.gz',
                  ),
                  validator: _requiredValidator,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  key: PacksScreen.thirdPartySha256FieldKey,
                  controller: _sha256Controller,
                  decoration: const InputDecoration(labelText: 'sha256 digest'),
                  validator: _requiredValidator,
                ),
              ] else ...[
                TextFormField(
                  key: PacksScreen.thirdPartyGitFieldKey,
                  controller: _gitController,
                  decoration: const InputDecoration(
                    labelText: 'Git repository URL',
                    hintText: 'https://git.example.com/pack.git',
                  ),
                  validator: _requiredValidator,
                ),
                const SizedBox(height: AppSpacing.md),
                TextFormField(
                  key: PacksScreen.thirdPartyRefFieldKey,
                  controller: _refController,
                  decoration: const InputDecoration(
                    labelText: 'Pinned commit ref (full SHA)',
                  ),
                  validator: _requiredValidator,
                ),
              ],
              const SizedBox(height: 12),
              // REQ-SECURITY-005 AC-004: optional, both-or-neither -- a
              // publisher-signed declaration is verified by the engine at
              // install; leaving both empty declares the pack unsigned.
              TextFormField(
                key: PacksScreen.thirdPartyPublisherFieldKey,
                controller: _publisherController,
                decoration: const InputDecoration(labelText: 'Publisher id'),
                validator: _publisherOrSignatureValidator,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: PacksScreen.thirdPartySignatureFieldKey,
                controller: _signatureController,
                decoration: const InputDecoration(labelText: 'Signature'),
                validator: _publisherOrSignatureValidator,
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  _error!,
                  key: PacksScreen.thirdPartyErrorKey,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: AppTypeScale.label.fontSize,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: PacksScreen.thirdPartyInstallConfirmKey,
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Install'),
        ),
      ],
    );
  }

  String? _requiredValidator(String? value) =>
      (value == null || value.trim().isEmpty) ? 'Required' : null;

  /// Both-or-neither: filling exactly one of publisher id / signature is a
  /// validation error, matching the server (REQ-SECURITY-005 AC-004).
  String? _publisherOrSignatureValidator(String? value) {
    final publisherFilled = _publisherController.text.trim().isNotEmpty;
    final signatureFilled = _signatureController.text.trim().isNotEmpty;
    if (publisherFilled == signatureFilled) {
      return null;
    }
    return 'Publisher id and signature must both be filled, or both left '
        'empty';
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final publisherId = _publisherController.text.trim();
    final signature = _signatureController.text.trim();
    final publisherArg = publisherId.isEmpty ? null : publisherId;
    final signatureArg = signature.isEmpty ? null : signature;
    try {
      final controller = context.read<PacksController>();
      final PackInstallResult result;
      if (_kind == _ThirdPartyKind.artifact) {
        result = await controller.installArtifact(
          name: _nameController.text.trim(),
          origin: _originController.text.trim(),
          sha256: _sha256Controller.text.trim(),
          publisherId: publisherArg,
          signature: signatureArg,
        );
      } else {
        result = await controller.installGit(
          name: _nameController.text.trim(),
          git: _gitController.text.trim(),
          ref: _refController.text.trim(),
          publisherId: publisherArg,
          signature: signatureArg,
        );
      }
      if (mounted) Navigator.of(context).pop(result);
    } on PackApiException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          // AC-004: the server's specific reason (unreachable origin, digest
          // mismatch, unsupported platform version, ...), shown verbatim.
          _error = e.message;
        });
      }
    }
  }
}
