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

/// The Ed25519 public key (base64) that the latest-release manifest on
/// artalized.com is signed with (REQ-UI-140): the Artalized publisher key,
/// which also signs the first-party packs.
///
/// `scripts/release_signature.py` reads this constant and refuses to sign with
/// any other key. A released client trusts only the key it was built with, so
/// changing this value after a release cuts that client off from update checks.
const String releaseManifestPublicKey =
    '3vWMoiJD/Myt62mpFIuiBxyAkkWevVcnigIIzdTEMuQ=';
