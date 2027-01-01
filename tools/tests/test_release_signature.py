# Copyright 2026 Dennis Logghe
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
"""scripts/release_signature.py: the detached signature of latest.json.

tools/tests/test_local_check_and_release.py covers how a release uses it. This file pins the
signature itself against a published vector, because every client already released depends on it.
"""

import base64
import importlib.util
import sys
from pathlib import Path

_SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "release_signature.py"
_spec = importlib.util.spec_from_file_location("release_signature", _SCRIPT)
release_signature = importlib.util.module_from_spec(_spec)
sys.modules["release_signature"] = release_signature
_spec.loader.exec_module(release_signature)

# RFC 8032 section 7.1, TEST 2.
_SEED = bytes.fromhex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
_PUBLIC_KEY = bytes.fromhex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
_MESSAGE = bytes.fromhex("72")
_SIGNATURE = bytes.fromhex(
    "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
    "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
)


def test_the_signature_file_is_the_base64_ed25519_signature_of_the_exact_bytes(tmp_path, monkeypatch):
    monkeypatch.setattr(release_signature, "client_public_key", lambda: _PUBLIC_KEY)
    key_file = tmp_path / "test.key"
    key_file.write_text(base64.b64encode(_SEED).decode(), encoding="utf-8")
    manifest = tmp_path / "latest.json"
    manifest.write_bytes(_MESSAGE)

    signature_file = release_signature.sign(manifest, key_file)

    assert signature_file == tmp_path / "latest.json.sig"
    assert base64.b64decode(signature_file.read_text(encoding="utf-8")) == _SIGNATURE
