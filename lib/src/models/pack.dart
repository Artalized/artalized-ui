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

import 'add_project_result.dart';

/// Registration state of one pack's pipelines, as reported by
/// `list_installed_packs`'s `state` discriminator (REQ-BUG-008).
///
/// Byte installation and pipeline registration are distinct concerns: a
/// first-party pack needs no install of its bytes yet can still have zero of
/// its pipelines registered, which is exactly the state this enum names
/// distinctly from [installed] so the UI never reports it as plainly
/// installed. [PackRegistrationState.fromWire] falls back to [installed] for
/// a missing or unrecognised wire value -- an older server that omits
/// `state` entirely, or a value this client does not yet know -- so an
/// unrecognised state can never leak into the UI as a raw label; it reads as
/// today's "installed" behaviour instead.
enum PackRegistrationState {
  installed,
  unregistered;

  static PackRegistrationState fromWire(String? value) {
    return value == 'unregistered'
        ? PackRegistrationState.unregistered
        : PackRegistrationState.installed;
  }
}

/// A pack's publisher-signature status (REQ-SECURITY-005 AC-004), as
/// `list_installed_packs`/`list_available_packs`'s `signature` entry
/// discriminates it.
enum PackSignatureStatus {
  /// A recorded publisher signature was verified at install.
  verified,

  /// No signature is recorded -- either the pack was never signed, or it is
  /// a vendored (locally modified) pack, which cannot inherit one.
  unsigned,

  /// Resolves from the platform install; not a signature claim.
  firstParty;

  static PackSignatureStatus fromWire(String? value) {
    switch (value) {
      case 'verified':
        return PackSignatureStatus.verified;
      case 'first_party':
        return PackSignatureStatus.firstParty;
      default:
        return PackSignatureStatus.unsigned;
    }
  }
}

/// A pack's publisher-signature identity (REQ-SECURITY-005 AC-004), parsed
/// from [PackSummary.fromJson]'s `signature` key. A missing key parses as
/// [PackSignatureStatus.unsigned] -- absence is absence, never a passed
/// check.
@immutable
class PackSignature {
  const PackSignature({
    this.status = PackSignatureStatus.unsigned,
    this.publisherId,
    this.publisherName,
  });

  factory PackSignature.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return const PackSignature();
    }
    return PackSignature(
      status: PackSignatureStatus.fromWire(json['status'] as String?),
      publisherId: json['publisher_id'] as String?,
      publisherName: json['publisher_name'] as String?,
    );
  }

  final PackSignatureStatus status;
  final String? publisherId;
  final String? publisherName;
}

/// One workflow pack, as surfaced by `list_installed_packs`/`list_available_packs`.
///
/// A manifest declares two independent version facts and they are modelled
/// separately here: [version] is the pack's own revision -- which revision of
/// the pack this workspace holds -- and [supportedArtalizedVersion] is the
/// range of platform versions the pack runs on. Either is null when the
/// manifest omitted it.
///
/// [vendored] is REQ-PLATFORM-037 AC-004: a pack an operator took ownership
/// of (moved from a fetched, origin-pinned copy into the workspace's authored
/// namespace, keeping a fix that would otherwise be lost on reinstall) is
/// visibly marked wherever pack identity is shown, so it is never
/// indistinguishable from the pristine pack it was forked from. Defaults to
/// `false` -- the field is present in the wire payload only when true, the
/// same optional-key convention `version`/`supportedArtalizedVersion` use in
/// spirit, except a missing key here reads as "not vendored" rather than
/// "unknown".
///
/// [pipelinesShipped], [pipelinesRegistered] and [state] are REQ-BUG-008:
/// the pipeline-registration facts that let a resolvable-but-unregistered
/// pack be told apart from a registered one. Parsed defensively (a missing
/// key reads as `0`/[PackRegistrationState.installed]) so this model does
/// not crash against an older server that predates these fields.
///
/// [description] is the optional manifest `description` (REQ-UI-123),
/// parsed defensively like the fields above.
@immutable
class PackSummary {
  const PackSummary({
    required this.name,
    this.version,
    this.supportedArtalizedVersion,
    this.vendored = false,
    this.pipelinesShipped = 0,
    this.pipelinesRegistered = 0,
    this.state = PackRegistrationState.installed,
    this.signature = const PackSignature(),
    this.provenance,
    this.generatedBy,
    this.generationKey,
    this.generationError,
    this.description,
    this.permissions,
    this.usable = true,
  });

  factory PackSummary.fromJson(Map<String, dynamic> json) {
    return PackSummary(
      name: json['name'] as String,
      version: json['version'] as String?,
      supportedArtalizedVersion:
          json['supported_artalized_version'] as String?,
      vendored: json['vendored'] as bool? ?? false,
      pipelinesShipped: json['pipelines_shipped'] as int? ?? 0,
      pipelinesRegistered: json['pipelines_registered'] as int? ?? 0,
      state: PackRegistrationState.fromWire(json['state'] as String?),
      signature: PackSignature.fromJson(
        json['signature'] as Map<String, dynamic>?,
      ),
      provenance: json['provenance'] as String?,
      generatedBy: json['generated_by'] as String?,
      generationKey: json['generation_key'] as String?,
      generationError: json['generation_error'] as String?,
      description: json['description'] as String?,
      permissions: json['permissions'] is List
          ? PackPermission.listFromJson(json['permissions'])
          : null,
      usable: json['usable'] as bool? ?? true,
    );
  }

  final String name;
  final String? version;
  final String? supportedArtalizedVersion;
  final bool vendored;
  final int pipelinesShipped;
  final int pipelinesRegistered;
  final PackRegistrationState state;
  final PackSignature signature;

  /// The layer the pack resolves in for the workspace: `authored`,
  /// `referenced`, `fetched`, `generated`, `personal` or `first_party`. Null
  /// against a server that predates the field.
  final String? provenance;

  /// The extension that generates the pack (REQ-PLATFORM-077); present only
  /// for a `generated` pack.
  final String? generatedBy;

  /// The content key of the generated pack's current version; null when
  /// generation failed or the pack is not generated.
  final String? generationKey;

  /// The generator's own reason when the pack could not be produced, shown
  /// verbatim; null for a healthy or non-generated pack.
  final String? generationError;

  /// One line saying what the pack is for, taken from its manifest when it
  /// declares one (REQ-UI-123). Null otherwise -- the Packs screen's search
  /// then matches the pack by name only.
  final String? description;

  /// What the pack's steps ask the owner of the server for; empty when they need
  /// nothing. Null against a server that predates the field.
  final List<PackPermission>? permissions;

  /// False while the pack lacks a permission that it needs: the server then
  /// starts none of its pipelines.
  final bool usable;

  /// Whether the pack resolves from the platform install rather than being
  /// installed into the project: removing it only unregisters its pipelines,
  /// and it stays installable afterwards.
  bool get isFirstParty => signature.status == PackSignatureStatus.firstParty;

  /// Whether an extension's generator produces the pack rather than it being
  /// authored, fetched or shipped (REQ-PLATFORM-077).
  bool get isGenerated => provenance == 'generated';
}

/// One reason a pipeline would be refused at startup, with the action that
/// fixes it (REQ-PLATFORM-075 AC 3). [reason] and [remedy] are the server's
/// own text, shown verbatim so the Packs screen, the run monitor and the API
/// all say the same thing.
@immutable
class ReadinessIssue {
  const ReadinessIssue({required this.reason, required this.remedy});

  factory ReadinessIssue.fromJson(Map<String, dynamic> json) {
    return ReadinessIssue(
      reason: json['reason'] as String? ?? '',
      remedy: json['remedy'] as String? ?? '',
    );
  }

  final String reason;
  final String remedy;
}

/// Whether one pipeline of a pack would pass startup validation, as the
/// server reports it in `pipeline_readiness` (REQ-PLATFORM-075 AC 3).
///
/// [pipeline] is the pipeline's file stem. A ready pipeline carries no
/// [issues]; a refused one carries at least one.
@immutable
class PipelineReadiness {
  const PipelineReadiness({
    required this.pack,
    required this.pipeline,
    required this.ready,
    this.issues = const [],
  });

  factory PipelineReadiness.fromJson(Map<String, dynamic> json) {
    final issues = json['issues'];
    return PipelineReadiness(
      pack: json['pack'] as String,
      pipeline: json['pipeline'] as String,
      ready: json['ready'] as bool? ?? true,
      issues: issues is List
          ? issues
              .map((entry) =>
                  ReadinessIssue.fromJson(entry as Map<String, dynamic>))
              .toList()
          : const [],
    );
  }

  /// Parses a `pipeline_readiness` list; a missing key (an older server)
  /// reads as no readiness data, never as an error.
  static List<PipelineReadiness> listFromJson(Object? json) {
    if (json is! List) {
      return const [];
    }
    return json
        .map((entry) =>
            PipelineReadiness.fromJson(entry as Map<String, dynamic>))
        .toList();
  }

  final String pack;
  final String pipeline;
  final bool ready;
  final List<ReadinessIssue> issues;
}

/// Outcome of installing a pack (bundled or third-party), including what the
/// install registered.
///
/// Mirrors [AddProjectResult]'s shape -- the server responds to
/// `install_packs` and `install_third_party_pack` with the same
/// `packs_installed` frame `add_project` uses -- but is modeled separately
/// from [AddProjectResult] since the two calls address different resources
/// (a pack install vs. a whole project) and evolving one must not silently
/// change the other's wire contract.
@immutable
class PackInstallResult {
  const PackInstallResult({
    this.packsInstalled = const [],
    this.pipelinesRegistered = 0,
    this.pipelineErrors = const [],
    this.pipelineReadiness = const [],
    this.missingPermissions = const [],
  });

  factory PackInstallResult.fromJson(Map<String, dynamic> json) {
    final packs = json['packs_installed'];
    final errors = json['pipeline_errors'];
    return PackInstallResult(
      packsInstalled: packs is List
          ? packs.map((entry) => entry as String).toList()
          : const [],
      pipelinesRegistered: json['pipelines_registered'] as int? ?? 0,
      pipelineErrors: errors is List
          ? errors
              .map((entry) =>
                  PackPipelineError.fromJson(entry as Map<String, dynamic>))
              .toList()
          : const [],
      pipelineReadiness: PipelineReadiness.listFromJson(
        json['pipeline_readiness'],
      ),
      missingPermissions: MissingPackPermissions.listFromStates(
        json['pack_permissions'],
      ),
    );
  }

  final List<String> packsInstalled;
  final int pipelinesRegistered;
  final List<PackPipelineError> pipelineErrors;

  /// Per-pipeline startup readiness of the installed packs
  /// (REQ-PLATFORM-075 AC 3); empty from a server that predates the field.
  final List<PipelineReadiness> pipelineReadiness;

  /// What the installed packs still need from the owner, one entry per pack.
  final List<MissingPackPermissions> missingPermissions;
}

/// One thing the steps of a pack ask the owner of the server for.
@immutable
class PackPermission {
  const PackPermission({required this.capability, required this.granted});

  static List<PackPermission> listFromJson(Object? json) => [
    if (json is List)
      for (final entry in json.whereType<Map<String, dynamic>>())
        PackPermission(
          capability: entry['capability'] as String? ?? '',
          granted: entry['granted'] as bool? ?? false,
        ),
  ];

  /// The wire name, such as `oauth_session`.
  final String capability;
  final bool granted;

  /// A few words for a switch.
  static String labelOf(String capability) => switch (capability) {
    'oauth_session' => 'Use my Claude login',
    'github_session' => 'Use my GitHub login',
    'repositories' => 'Reach the other repositories of this project',
    'generated_executables' => 'Run the programs of its generator',
    _ => capability,
  };

  /// What allowing it means.
  static String explanationOf(String capability) => switch (capability) {
    'oauth_session' =>
      "Its AI steps run with the Claude login of the server's computer and "
          'count toward that subscription.',
    'github_session' =>
      "The steps that ask for it get the GitHub login of the server's "
          'computer.',
    'repositories' =>
      'The steps that ask for them can read and change the other repositories '
          'that this project declared.',
    'generated_executables' =>
      'Its steps can run the programs that its generator declares.',
    _ => 'The server asks for this permission under the name $capability.',
  };
}

/// A pack that cannot be used until the owner of the server allows more.
@immutable
class MissingPackPermissions {
  const MissingPackPermissions({
    required this.pack,
    required this.capabilities,
    this.mayAllow = true,
  });

  /// Reads the `pack_permissions` of an install reply.
  static List<MissingPackPermissions> listFromStates(Object? states) => [
    if (states is List)
      for (final state in states.whereType<Map<String, dynamic>>())
        if (PackPermission.listFromJson(state['permissions'])
                .where((permission) => !permission.granted)
                .map((permission) => permission.capability)
                .toList()
            case final missing when missing.isNotEmpty)
          MissingPackPermissions(
            pack: state['pack'] as String? ?? '',
            capabilities: missing,
          ),
  ];

  /// Reads the server's refusal to start a run, or null for any other error.
  static MissingPackPermissions? tryParse(Map<String, dynamic> error) {
    final pack = error['pack'];
    final capabilities = error['capabilities'];
    if (error['code'] != 'pack_permissions_missing' ||
        pack is! String ||
        capabilities is! List) {
      return null;
    }
    return MissingPackPermissions(
      pack: pack,
      capabilities: capabilities.whereType<String>().toList(),
      mayAllow: error['may_allow'] as bool? ?? false,
    );
  }

  final String pack;
  final List<String> capabilities;

  /// Whether the signed-in person is the owner, who alone can allow it.
  final bool mayAllow;
}

/// Which packs may use the Claude login of the server's computer: the server's
/// `oauth_session` pack grants. A sandboxed AI step has no login without one.
@immutable
class ClaudeLoginGrants {
  const ClaudeLoginGrants({this.packs = const {}, this.everyPack = false});

  /// Reads the `grants` of a `pack_grants` reply; a grant without a pack covers
  /// every pack.
  factory ClaudeLoginGrants.fromJson(Object? grants) {
    final names = [
      if (grants is List)
        for (final grant in grants.whereType<Map<String, dynamic>>())
          if (grant['capability'] == capability) grant['pack'] as String?,
    ];
    return ClaudeLoginGrants(
      packs: names.nonNulls.toSet(),
      everyPack: names.contains(null),
    );
  }

  /// The wire name of the capability.
  static const capability = 'oauth_session';

  /// The packs allowed by name.
  final Set<String> packs;

  /// Whether one grant covers every pack.
  final bool everyPack;

  /// Whether [packName] may use the login. A pipeline of no pack (null) may only
  /// when every pack may.
  bool allows(String? packName) => everyPack || packs.contains(packName);

  ClaudeLoginGrants withPack(String packName, {required bool allowed}) =>
      ClaudeLoginGrants(
        everyPack: everyPack,
        packs: allowed
            ? {...packs, packName}
            : packs.difference({packName}),
      );
}

/// A run that failed because its AI steps had no Claude login, read from the
/// run's failure reason. The server names there the pack it checked the grant
/// against, which is the pack to allow.
@immutable
class MissingClaudeLogin {
  const MissingClaudeLogin({required this.pack, required this.switchedOff});

  /// The pack to allow, or null when the pipeline belongs to none: only a grant
  /// for every pack covers that one.
  final String? pack;

  /// Whether the reason also names the server setting that withholds the login
  /// from every pack.
  final bool switchedOff;

  // The engine's own marker of this failure, and the command it advises.
  static const _marker = 'assistant login missing:';
  static final _grantCommand = RegExp(
    r'artalized pack grant --capability oauth_session(?: --pack ([^\s`<>]+))?',
  );

  /// Null when [failureReason] is another failure, or one no grant can end,
  /// such as an expired login.
  static MissingClaudeLogin? tryParse(String? failureReason) {
    if (failureReason == null || !failureReason.contains(_marker)) return null;
    final command = _grantCommand.firstMatch(failureReason);
    if (command == null) return null;
    return MissingClaudeLogin(
      pack: command.group(1),
      switchedOff: failureReason.contains('sandbox.grant_oauth_session'),
    );
  }
}
