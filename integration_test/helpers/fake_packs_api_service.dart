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

/// In-memory [PacksApiService] test double. Installs and removals mutate
/// [installed] so a screen driven against this fake sees the same
/// list-then-mutate-then-reload cycle the real server exhibits.
class FakePacksApiService implements PacksApiService {
  FakePacksApiService({
    List<PackSummary>? initialInstalled,
    List<PackSummary>? available,
    this.installFailureMessage,
    this.installFailureField,
    List<PipelineReadiness>? readiness,
    this.readinessOnInstall = const [],
    this.readinessFetchFails = false,
    this.claudeLogin = const ClaudeLoginGrants(),
    this.claudeLoginFetchFails = false,
    this.claudeLoginFailure,
  })  : readiness = readiness ?? const [],
        installed = initialInstalled != null ? List.of(initialInstalled) : [],
        available = available ?? const [];

  final List<PackSummary> installed;
  final List<PackSummary> available;

  /// When set, every install call throws [PackApiException] with this
  /// message -- exercises AC-004's specific-reason reporting.
  final String? installFailureMessage;
  final String? installFailureField;

  /// What `packs.readiness` answers with.
  final List<PipelineReadiness> readiness;

  /// What the `packs_installed` reply of any install carries as
  /// `pipeline_readiness`.
  final List<PipelineReadiness> readinessOnInstall;

  /// When true, `packs.readiness` fails -- the marks must then come from the
  /// install reply alone, and the pack list must still render.
  final bool readinessFetchFails;

  /// The packs that may use the Claude login, as allowed and withdrawn so far.
  ClaudeLoginGrants claudeLogin;

  /// When true, listing the grants fails, as on a server without the verb.
  final bool claudeLoginFetchFails;

  /// When set, allowing the login is refused with this message.
  final String? claudeLoginFailure;

  final List<String> installBundledCalls = [];
  final List<Map<String, String?>> installArtifactCalls = [];
  final List<Map<String, String?>> installGitCalls = [];
  final List<String> removeCalls = [];

  @override
  Future<List<PackSummary>> listInstalledPacks(String workspacePath) async =>
      installed.map(_withPermissions).toList();

  @override
  Future<List<PackSummary>> listAvailablePacks() async => List.of(available);

  @override
  Future<PackInstallResult> installBundledPack(
    String projectId,
    String packName,
  ) async {
    installBundledCalls.add(packName);
    if (installFailureMessage != null) {
      throw PackApiException(installFailureMessage!, field: installFailureField);
    }
    // Mirrors the real server's `install_packs` + reconcile round trip: a
    // pack already present -- most notably one in the unregistered state
    // this fake exists to exercise -- transitions to fully registered in
    // place rather than gaining a second, duplicate entry. A fixture whose
    // wire shape and behaviour diverge from the server here would make the
    // suite false-green.
    final existingIndex = installed.indexWhere((pack) => pack.name == packName);
    final template = existingIndex >= 0
        ? installed[existingIndex]
        : available.firstWhere(
            (pack) => pack.name == packName,
            orElse: () => PackSummary(name: packName),
          );
    final registered = PackSummary(
      name: packName,
      version: template.version,
      supportedArtalizedVersion: template.supportedArtalizedVersion,
      vendored: template.vendored,
      pipelinesShipped: template.pipelinesShipped,
      pipelinesRegistered: template.pipelinesShipped,
      state: PackRegistrationState.installed,
      signature: template.signature,
      description: template.description,
    );
    if (existingIndex >= 0) {
      installed[existingIndex] = registered;
    } else {
      installed.add(registered);
    }
    return PackInstallResult(
      packsInstalled: [packName],
      pipelineReadiness: readinessOnInstall,
      missingPermissions: _missingPermissions(packName),
    );
  }

  @override
  Future<PackInstallResult> installArtifactPack(
    String projectId, {
    required String name,
    required String origin,
    required String sha256,
    String? publisherId,
    String? signature,
  }) async {
    installArtifactCalls.add({
      'name': name,
      'origin': origin,
      'sha256': sha256,
      'publisher': publisherId,
      'signature': signature,
    });
    if (installFailureMessage != null) {
      throw PackApiException(installFailureMessage!, field: installFailureField);
    }
    installed.add(PackSummary(name: name));
    return PackInstallResult(
      packsInstalled: [name],
      missingPermissions: _missingPermissions(name),
    );
  }

  @override
  Future<PackInstallResult> installGitPack(
    String projectId, {
    required String name,
    required String git,
    required String ref,
    String? publisherId,
    String? signature,
  }) async {
    installGitCalls.add({
      'name': name,
      'git': git,
      'ref': ref,
      'publisher': publisherId,
      'signature': signature,
    });
    if (installFailureMessage != null) {
      throw PackApiException(installFailureMessage!, field: installFailureField);
    }
    installed.add(PackSummary(name: name));
    return PackInstallResult(
      packsInstalled: [name],
      missingPermissions: _missingPermissions(name),
    );
  }

  @override
  Future<List<PipelineReadiness>> getReadiness(String projectId) async {
    if (readinessFetchFails) {
      throw PackApiException('readiness unavailable');
    }
    return List.of(readiness);
  }

  @override
  Future<void> removePack(String projectId, String packName) async {
    removeCalls.add(packName);
    // Mirrors the real `remove_pack`: it retires the pack's pipelines and never
    // refuses for them. A pack the platform ships goes on resolving, now
    // reported unregistered -- which is Available; any other pack is deleted
    // from the project.
    final index = installed.indexWhere((pack) => pack.name == packName);
    if (index < 0) {
      throw PackApiException(
        "Pack '$packName' is not installed in this project.",
        field: 'pack',
      );
    }
    final pack = installed[index];
    if (pack.isFirstParty && pack.pipelinesShipped > 0) {
      installed[index] = PackSummary(
        name: pack.name,
        version: pack.version,
        supportedArtalizedVersion: pack.supportedArtalizedVersion,
        pipelinesShipped: pack.pipelinesShipped,
        pipelinesRegistered: 0,
        state: PackRegistrationState.unregistered,
        signature: pack.signature,
        description: pack.description,
      );
      return;
    }
    if (!pack.isFirstParty) {
      installed.removeAt(index);
    }
  }

  @override
  Future<ClaudeLoginGrants> getClaudeLoginGrants() async {
    if (claudeLoginFetchFails) throw PackApiException('Unknown message type');
    return claudeLogin;
  }

  /// What each pack still needs from the owner. An install reports it, as does
  /// the pack list, until [allowPermission] gives it.
  final Map<String, List<PackPermission>> permissions = {};

  @override
  Future<void> allowPermission(String packName, String capability) async {
    if (claudeLoginFailure != null) throw PackApiException(claudeLoginFailure!);
    _setPermission(packName, capability, granted: true);
  }

  @override
  Future<void> withdrawPermission(String packName, String capability) async =>
      _setPermission(packName, capability, granted: false);

  void _setPermission(
    String packName,
    String capability, {
    required bool granted,
  }) {
    permissions[packName] = [
      for (final permission in permissions[packName] ?? <PackPermission>[])
        permission.capability == capability
            ? PackPermission(capability: capability, granted: granted)
            : permission,
    ];
  }

  PackSummary _withPermissions(PackSummary pack) {
    final needed = permissions[pack.name];
    return needed == null
        ? pack
        : PackSummary(
            name: pack.name,
            version: pack.version,
            pipelinesShipped: pack.pipelinesShipped,
            pipelinesRegistered: pack.pipelinesRegistered,
            state: pack.state,
            signature: pack.signature,
            description: pack.description,
            permissions: needed,
            usable: needed.every((permission) => permission.granted),
          );
  }

  List<MissingPackPermissions> _missingPermissions(String packName) {
    final missing = [
      for (final permission in permissions[packName] ?? <PackPermission>[])
        if (!permission.granted) permission.capability,
    ];
    return [
      if (missing.isNotEmpty)
        MissingPackPermissions(pack: packName, capabilities: missing),
    ];
  }

  @override
  Future<void> allowClaudeLogin(String? packName) async {
    if (claudeLoginFailure != null) throw PackApiException(claudeLoginFailure!);
    claudeLogin = packName == null
        ? ClaudeLoginGrants(packs: claudeLogin.packs, everyPack: true)
        : claudeLogin.withPack(packName, allowed: true);
  }

  @override
  Future<void> withdrawClaudeLogin(String? packName) async {
    claudeLogin = packName == null
        ? ClaudeLoginGrants(packs: claudeLogin.packs)
        : claudeLogin.withPack(packName, allowed: false);
  }
}
