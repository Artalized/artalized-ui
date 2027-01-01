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

import 'package:flutter/widgets.dart';

import '../models/pack.dart';
import 'pack_permissions_dialog.dart';
import 'packs_api_service.dart';

/// Drives the Packs screen: loads the packs of one project, partitions them
/// into what the project has installed and what it can install, filters both
/// by a search query, and mediates every install/remove call through
/// [PacksApiService] (REQ-UI-123).
class PacksController extends ChangeNotifier {
  PacksController(
    this._service, {
    required this.projectId,
    required this.workspacePath,
    this.onPipelinesChanged,
  });

  final PacksApiService _service;
  final String projectId;
  final String workspacePath;

  /// Called after an install or removal changed which pipelines the project
  /// has registered, so the project's pipeline list can re-fetch itself
  /// without a screen reload. Failures are the callee's to absorb.
  Future<void> Function()? onPipelinesChanged;

  List<PackSummary> _installedPacks = const [];
  List<PackSummary> _availablePacks = const [];
  List<PackSummary> _visibleInstalled = const [];
  List<PackSummary> _visibleAvailable = const [];
  Map<String, List<PipelineReadiness>> _readinessByPack = {};
  final Set<String> _installing = {};
  ClaudeLoginGrants? _claudeLogin;
  final Set<String> _changingClaudeLogin = {};
  String _query = '';
  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isDisposed = false;
  String? _error;

  /// The packs the server reports in the `installed` state that match the
  /// current search: at least one pipeline registered in the project, or a
  /// held pack that ships no pipelines.
  List<PackSummary> get installedPacks => _visibleInstalled;

  /// The packs the project can install or register that match the current
  /// search: bundled packs not yet registered, and held packs reported
  /// `unregistered`. A pack is never in both this and [installedPacks].
  List<PackSummary> get availablePacks => _visibleAvailable;

  /// Every Installed pack, regardless of the search query.
  int get totalInstalledCount => _installedPacks.length;

  /// Every Available pack, regardless of the search query.
  int get totalAvailableCount => _availablePacks.length;

  /// The current search text, trimmed.
  String get query => _query;

  /// Names of the packs whose install call is in flight.
  Set<String> get installingPacks => Set.unmodifiable(_installing);

  /// Startup readiness of each pack's pipelines, keyed by pack name
  /// (REQ-PLATFORM-075 AC 3). A pack with no entry has no readiness data --
  /// the screen shows no marks for it.
  Map<String, List<PipelineReadiness>> get readinessByPack =>
      Map.unmodifiable(_readinessByPack);

  /// Which packs may use the Claude login of the server's computer, or null
  /// while unknown: the screen then offers no switch.
  ClaudeLoginGrants? get claudeLogin => _claudeLogin;

  /// Names of the packs whose Claude login switch is being changed.
  Set<String> get changingClaudeLogin => Set.unmodifiable(_changingClaudeLogin);

  bool get isLoading => _isLoading;

  /// Whether a load has ever completed. A reload after an install or removal
  /// must not blank the screen the way the first load does.
  bool get hasLoaded => _hasLoaded;
  String? get error => _error;

  Future<void> load() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final results = await Future.wait([
        _service.listInstalledPacks(workspacePath),
        _service.listAvailablePacks(),
      ]);
      _partition(results[0], results[1]);
      _error = null;
      _hasLoaded = true;
      unawaited(_loadClaudeLogin());
      await _loadReadiness();
    } on PackApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Filters both sections by [value], matched case-insensitively against a
  /// pack's name and description as the user types.
  void setQuery(String value) {
    final trimmed = value.trim();
    if (trimmed == _query) return;
    _query = trimmed;
    _applyQuery();
    notifyListeners();
  }

  /// Splits the server's two listings into the two sections.
  ///
  /// The held-pack listing is the authority on registration: a pack it reports
  /// `installed` is Installed, and one it reports `unregistered` is Available
  /// -- registering it is exactly what installing it does. A bundled pack the
  /// held listing does not mention at all is Available too. Whatever the
  /// available listing says about a pack the project holds registered is
  /// ignored, so no pack lands in both sections.
  void _partition(List<PackSummary> held, List<PackSummary> bundled) {
    final heldNames = {for (final pack in held) pack.name};
    _installedPacks = [
      for (final pack in held)
        if (pack.state == PackRegistrationState.installed) pack,
    ];
    _availablePacks = [
      for (final pack in held)
        if (pack.state == PackRegistrationState.unregistered) pack,
      for (final pack in bundled)
        if (!heldNames.contains(pack.name)) pack,
    ]..sort((a, b) => a.name.compareTo(b.name));
    _applyQuery();
  }

  void _applyQuery() {
    _visibleInstalled = _filtered(_installedPacks);
    _visibleAvailable = _filtered(_availablePacks);
  }

  /// With no query the section keeps its order. With one, packs whose whole
  /// name equals it come first, then name prefixes, name substrings and
  /// description matches, each group by name -- so `pack-1` leads `pack-10`
  /// and `pack-100` among a thousand packs.
  List<PackSummary> _filtered(List<PackSummary> packs) {
    if (_query.isEmpty) return packs;
    final needle = _query.toLowerCase();
    final ranked = <(int, PackSummary)>[];
    for (final pack in packs) {
      final rank = _matchRank(pack, needle);
      if (rank >= 0) ranked.add((rank, pack));
    }
    ranked.sort((a, b) {
      final byRank = a.$1.compareTo(b.$1);
      return byRank != 0 ? byRank : a.$2.name.compareTo(b.$2.name);
    });
    return [for (final entry in ranked) entry.$2];
  }

  static int _matchRank(PackSummary pack, String needle) {
    final name = pack.name.toLowerCase();
    if (name == needle) return 0;
    if (name.startsWith(needle)) return 1;
    if (name.contains(needle)) return 2;
    final description = pack.description?.toLowerCase();
    if (description != null && description.contains(needle)) return 3;
    return -1;
  }

  /// Fetches readiness without letting a failure touch the pack list: the
  /// marks are an enrichment, so a failed fetch keeps whatever marks are
  /// already held and shows none that are missing.
  Future<void> _loadReadiness() async {
    try {
      _readinessByPack = _groupByPack(await _service.getReadiness(projectId));
    } catch (_) {
      // Readiness is optional context; the pack list stays usable.
    }
  }

  /// Optional like the readiness marks: only the owner may read the grants, and
  /// an older server has none. The list does not wait for it.
  Future<void> _loadClaudeLogin() async {
    try {
      _claudeLogin = await _service.getClaudeLoginGrants();
    } catch (_) {
      _claudeLogin = null;
    }
    if (!_isDisposed) notifyListeners();
  }

  /// Lets [packName] use the Claude login, or takes that back. Rethrows
  /// [PackApiException] with the server's reason.
  Future<void> setClaudeLogin(String packName, {required bool allowed}) async {
    _changingClaudeLogin.add(packName);
    notifyListeners();
    try {
      await (allowed
          ? _service.allowClaudeLogin(packName)
          : _service.withdrawClaudeLogin(packName));
      _claudeLogin = _claudeLogin?.withPack(packName, allowed: allowed);
    } finally {
      _changingClaudeLogin.remove(packName);
      notifyListeners();
    }
  }

  /// Gives [packName] a permission, or takes it back, and reloads the packs.
  /// Rethrows [PackApiException] with the server's reason.
  Future<void> setPermission(
    String packName,
    String capability, {
    required bool allowed,
  }) async {
    await (allowed
        ? _service.allowPermission(packName, capability)
        : _service.withdrawPermission(packName, capability));
    await load();
  }

  /// Asks the owner for what [missing] names, and reloads the packs after a yes.
  Future<void> askForPermissions(
    BuildContext context,
    MissingPackPermissions missing,
  ) async {
    final allowed = await PackPermissionsDialog.show(
      context,
      missing: missing,
      service: _service,
    );
    if (allowed && !_isDisposed) await load();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  /// Folds an install reply's readiness over the held marks, replacing the
  /// installed packs' entries -- the reply is the newest word on them.
  void _applyInstallReadiness(PackInstallResult result) {
    if (result.pipelineReadiness.isEmpty) {
      return;
    }
    _readinessByPack = {
      ..._readinessByPack,
      ..._groupByPack(result.pipelineReadiness),
    };
    notifyListeners();
  }

  static Map<String, List<PipelineReadiness>> _groupByPack(
    List<PipelineReadiness> readiness,
  ) {
    final grouped = <String, List<PipelineReadiness>>{};
    for (final entry in readiness) {
      grouped.putIfAbsent(entry.pack, () => []).add(entry);
    }
    return grouped;
  }

  Future<void> _notifyPipelinesChanged() async {
    final callback = onPipelinesChanged;
    if (callback != null) {
      await callback();
    }
  }

  /// Installs a bundled pack from its Available row, registering its
  /// pipelines. Returns the install report after reloading both sections and
  /// asking the project's pipeline list to refresh. Rethrows
  /// [PackApiException] so the row can show the server's specific reason.
  Future<PackInstallResult> installBundled(String packName) async {
    _installing.add(packName);
    notifyListeners();
    try {
      final result = await _service.installBundledPack(projectId, packName);
      await load();
      _applyInstallReadiness(result);
      await _notifyPipelinesChanged();
      return result;
    } finally {
      _installing.remove(packName);
      notifyListeners();
    }
  }

  /// Declares and installs a third-party artifact pack.
  /// [publisherId]/[signature] are REQ-SECURITY-005 AC-004.
  Future<PackInstallResult> installArtifact({
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  }) async {
    final result = await _service.installArtifactPack(
      projectId,
      name: name,
      origin: origin,
      sha256: sha256,
      publisherId: publisherId,
      signature: signature,
    );
    await load();
    _applyInstallReadiness(result);
    await _notifyPipelinesChanged();
    return result;
  }

  /// Declares and installs a third-party git pack.
  /// [publisherId]/[signature] are REQ-SECURITY-005 AC-004.
  Future<PackInstallResult> installGit({
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  }) async {
    final result = await _service.installGitPack(
      projectId,
      name: name,
      git: git,
      ref: ref,
      publisherId: publisherId,
      signature: signature,
    );
    await load();
    _applyInstallReadiness(result);
    await _notifyPipelinesChanged();
    return result;
  }

  /// Removes an Installed pack. The server retires its pipelines; a bundled
  /// pack then reloads under Available and a third-party pack leaves both
  /// sections. The project's pipeline list is asked to refresh either way.
  /// Rethrows [PackApiException] with the server's reason.
  Future<void> removePack(String packName) async {
    await _service.removePack(projectId, packName);
    await load();
    await _notifyPipelinesChanged();
  }
}
