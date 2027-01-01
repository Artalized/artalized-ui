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

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../skills/skill_api_service.dart';

/// In-memory [SkillApiService] for the offline demo and widget tests.
///
/// Any bare skill reference serves a generic sample document; references
/// qualified with a first-party pack name are read-only, with the server's
/// wording. A read or write that carries a [SkillBinding] resolves its
/// reference as a node contract the way the server does (REQ-UI-117): a
/// `<workflow>.<node>` contract maps into [boundPack], whose nodes are
/// nested as `<workflow>/<node>` (any other contract stays a workspace-owned
/// skill), and a contract listed in [missingContracts]
/// reports the server's not-found wording naming the contract and the
/// binding profile. A binding that names a node run ([SkillBinding.nodeRun],
/// REQ-BUG-031) resolves the same way, but the skill belongs to a pack the
/// platform generated into an external config root, so it is read-only and its
/// path is absolute, as the server reports it. [simulateExternalChange] makes the conflict path
/// demonstrable.
class DemoSkillApiService implements SkillApiService {
  DemoSkillApiService({
    this.firstPartyPacks = const {'reference', 'artalized', 'acme'},
    this.boundPack = 'acme',
    this.missingContracts = const {},
  });

  final Set<String> firstPartyPacks;

  /// The pack a bound `<workflow>.<node>` contract resolves into.
  final String boundPack;

  /// Bound contracts that resolve to no skill.
  final Set<String> missingContracts;
  final Map<String, String> _contents = {};

  /// The external config root the demo's generated packs live under.
  static const demoConfigRoot = '/home/demo/.config/artalized';

  static String hashOf(String content) =>
      'sha256:${sha256.convert(utf8.encode(content))}';

  static String sampleSkill(String node) =>
      '''
# $node skill

You are the **$node** step of the pipeline. Work through the input and
report back.

## Guidelines

- Read the upstream output before deciding anything
- Keep answers short and *specific*
- Cite the file and line when you refer to code

## Output

Reply with a JSON object:

```json
{"verdict": "ok", "notes": ["..."]}
```

| Verdict | Meaning |
| ------- | ------- |
| ok      | Nothing to change |
| revise  | Needs another pass |

See the [skill authoring guide](https://example.com/skills) for more.
''';

  _ResolvedDemoSkill _resolve(String skillRef, SkillBinding? binding) {
    if (binding == null) {
      final separator = skillRef.indexOf(':');
      final node = skillRef.contains(':') ? skillRef.split(':').last : skillRef;
      return _ResolvedDemoSkill(
        storageKey: skillRef,
        node: node,
        pack: separator < 0 ? null : _firstPartyPackOf(skillRef),
      );
    }
    final profile = binding.bindingProfile ?? 'default';
    final nodeRunId = binding.nodeRunId;
    if (missingContracts.contains(skillRef)) {
      final through = nodeRunId == null
          ? ''
          : " through the pipeline of node run '$nodeRunId'";
      throw SkillReadException(
        'not_found',
        "Skill not found for contract '$skillRef'$through "
            "(binding profile '$profile')",
      );
    }
    final dot = skillRef.indexOf('.');
    if (dot <= 0) {
      // A contract with no `<workflow>.<node>` shape is a workspace-owned
      // skill: no binding entry, no pack, the plain lookup.
      return _resolve(skillRef, null);
    }
    final generated = nodeRunId != null;
    final nodePath =
        '${skillRef.substring(0, dot)}/${skillRef.substring(dot + 1)}';
    return _ResolvedDemoSkill(
      storageKey: '$boundPack:$nodePath',
      node: nodePath,
      pack: !generated && firstPartyPacks.contains(boundPack)
          ? boundPack
          : null,
      packName: boundPack,
      generated: generated,
    );
  }

  String? _firstPartyPackOf(String skillRef) {
    final separator = skillRef.indexOf(':');
    if (separator < 0) return null;
    final pack = skillRef.substring(0, separator);
    return firstPartyPacks.contains(pack) ? pack : null;
  }

  @override
  Future<SkillDocument> readSkill(
    String workspace,
    String skillRef, {
    SkillBinding? binding,
  }) async {
    final resolved = _resolve(skillRef, binding);
    final pack = resolved.pack;
    final content =
        _contents[resolved.storageKey] ?? sampleSkill(resolved.node);
    if (resolved.generated) {
      return SkillDocument(
        skillRef: skillRef,
        content: content,
        contentHash: hashOf(content),
        path: '$demoConfigRoot/generated-packs/${resolved.packName}/nodes/'
            '${resolved.node}/context.md',
        readOnly: true,
        readOnlyReason: "Skill '$skillRef' belongs to the generated pack "
            "'${resolved.packName}'. Change the extension that generates the "
            'pack instead of this copy.',
      );
    }
    return SkillDocument(
      skillRef: skillRef,
      content: content,
      contentHash: hashOf(content),
      path: pack != null
          ? 'platform:$pack/nodes/${resolved.node}/context.md'
          : resolved.packName != null
          ? '.artalized/packs/${resolved.packName}/nodes/${resolved.node}/context.md'
          : '.artalized/nodes/${resolved.node}/context.md',
      readOnly: pack != null,
      readOnlyReason: pack == null
          ? null
          : "Skill '$skillRef' belongs to pack '$pack', which ships with the "
                'platform and is not editable in this project. Copy the node '
                'into .artalized/nodes/ and edit that copy instead.',
    );
  }

  @override
  Future<SkillSaveResult> writeSkill(
    String workspace,
    String skillRef,
    String content, {
    String? expectedHash,
    SkillBinding? binding,
  }) async {
    final resolved = _resolve(skillRef, binding);
    final current = await readSkill(workspace, skillRef, binding: binding);
    if (resolved.pack != null || resolved.generated) {
      return SkillSaveRefused('read_only', current.readOnlyReason!);
    }
    if (expectedHash != null && expectedHash != current.contentHash) {
      return SkillSaveConflict(current.contentHash);
    }
    _contents[resolved.storageKey] = content;
    return SkillSaveOk(hashOf(content));
  }

  /// Simulates another writer changing the skill after the editor read it.
  void simulateExternalChange(
    String skillRef,
    String content, {
    SkillBinding? binding,
  }) {
    _contents[_resolve(skillRef, binding).storageKey] = content;
  }
}

class _ResolvedDemoSkill {
  const _ResolvedDemoSkill({
    required this.storageKey,
    required this.node,
    required this.pack,
    this.packName,
    this.generated = false,
  });

  /// Identifies the document in the in-memory store.
  final String storageKey;

  /// The node path under the pack's `nodes` directory.
  final String node;

  /// The first-party pack owning the skill, or null when it is editable.
  final String? pack;

  /// The pack a bound reference resolved into, first-party or not.
  final String? packName;

  /// True when the pack was generated into the external config root, so the
  /// skill is read-only and its path is absolute.
  final bool generated;
}
