#!/usr/bin/env python3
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
"""Sign and verify the latest-release manifest (REQ-UI-140).

The signature is detached: `latest.json.sig` holds the base64 Ed25519 signature over the exact
bytes of `latest.json`. The private key is a file holding a base64 32-byte seed, as
`artalized-engine publisher-keygen` writes it. The public key is the one built into the client
(lib/src/config/release_manifest_public_key.dart), so a release can never be signed with a key
its own clients would reject.

Ed25519 comes from the `openssl` command line (3.0 or newer), so a release needs no Python
package. The private key reaches openssl on stdin only: never on a command line or in a file.

Usage:
    scripts/release_signature.py check-key --key-file KEY
    scripts/release_signature.py sign --key-file KEY MANIFEST      (writes MANIFEST.sig)
    scripts/release_signature.py verify --signature SIG MANIFEST
"""

from __future__ import annotations

import argparse
import base64
import binascii
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
PUBLIC_KEY_SOURCE = REPO_ROOT / "lib" / "src" / "config" / "release_manifest_public_key.dart"

_PUBLIC_KEY_RE = re.compile(r"releaseManifestPublicKey\s*=\s*'([^']+)'")
_KEY_LENGTH = 32
_SIGNATURE_LENGTH = 64
# The fixed DER headers (RFC 8410) that turn a raw Ed25519 key into the form openssl reads.
_PRIVATE_KEY_DER_HEADER = bytes.fromhex("302e020100300506032b657004220420")
_PUBLIC_KEY_DER_HEADER = bytes.fromhex("302a300506032b6570032100")


class SignatureError(Exception):
    """The manifest cannot be signed, or its signature is not valid."""


def _decode(encoded: str, length: int, label: str) -> bytes:
    # The messages never quote the value: it may be the private key.
    try:
        raw = base64.b64decode(encoded.strip(), validate=True)
    except (binascii.Error, ValueError):
        raise SignatureError(f"{label} is not valid base64") from None
    if len(raw) != length:
        raise SignatureError(f"{label} must decode to {length} bytes")
    return raw


def _pem(label: str, der: bytes) -> bytes:
    return f"-----BEGIN {label}-----\n{base64.b64encode(der).decode()}\n-----END {label}-----\n".encode()


def _openssl(arguments: list[str], key_pem: bytes) -> subprocess.CompletedProcess:
    try:
        return subprocess.run(["openssl", *arguments], input=key_pem, capture_output=True, check=False)
    except FileNotFoundError:
        raise SignatureError("openssl is not installed") from None


def client_public_key(source: Path = PUBLIC_KEY_SOURCE) -> bytes:
    """The public key built into the client."""
    match = _PUBLIC_KEY_RE.search(source.read_text(encoding="utf-8"))
    if match is None:
        raise SignatureError(f"no releaseManifestPublicKey in {source}")
    return _decode(match.group(1), _KEY_LENGTH, "releaseManifestPublicKey")


def load_signing_key(key_file: Path) -> bytes:
    """The private key as PEM, refused unless it matches the public key built into the client."""
    if not key_file.is_file():
        raise SignatureError(f"no signing key at {key_file}")
    seed = _decode(key_file.read_text(encoding="utf-8", errors="replace"), _KEY_LENGTH, f"the key in {key_file}")
    key_pem = _pem("PRIVATE KEY", _PRIVATE_KEY_DER_HEADER + seed)
    derived = _openssl(["pkey", "-pubout", "-outform", "DER"], key_pem)
    if derived.returncode != 0:
        raise SignatureError("openssl cannot read the signing key; Ed25519 needs OpenSSL 3.0 or newer")
    if derived.stdout != _PUBLIC_KEY_DER_HEADER + client_public_key():
        raise SignatureError(f"the key in {key_file} does not match the public key built into the client")
    return key_pem


def sign(manifest: Path, key_file: Path) -> Path:
    """Write the detached signature of `manifest` beside it and return its path."""
    key_pem = load_signing_key(key_file)
    signed = _openssl(["pkeyutl", "-sign", "-rawin", "-inkey", "/dev/stdin", "-in", str(manifest)], key_pem)
    if signed.returncode != 0 or len(signed.stdout) != _SIGNATURE_LENGTH:
        raise SignatureError(f"openssl could not sign {manifest}")
    signature_file = manifest.with_name(manifest.name + ".sig")
    signature_file.write_text(base64.b64encode(signed.stdout).decode() + "\n", encoding="utf-8")
    verify(manifest, signature_file)
    return signature_file


def verify(manifest: Path, signature_file: Path) -> None:
    """Raise unless `signature_file` signs `manifest` under the client's public key."""
    signature = _decode(signature_file.read_text(encoding="utf-8", errors="replace"), _SIGNATURE_LENGTH, str(signature_file))
    key_pem = _pem("PUBLIC KEY", _PUBLIC_KEY_DER_HEADER + client_public_key())
    with tempfile.NamedTemporaryFile(prefix="artalized-manifest-", suffix=".sig") as raw_signature:
        raw_signature.write(signature)
        raw_signature.flush()
        checked = _openssl(
            ["pkeyutl", "-verify", "-rawin", "-pubin", "-inkey", "/dev/stdin"]
            + ["-sigfile", raw_signature.name, "-in", str(manifest)],
            key_pem,
        )
    if checked.returncode != 0:
        raise SignatureError(f"{signature_file} is not a valid signature of {manifest}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    check_parser = commands.add_parser("check-key")
    check_parser.add_argument("--key-file", required=True, type=Path)
    sign_parser = commands.add_parser("sign")
    sign_parser.add_argument("--key-file", required=True, type=Path)
    sign_parser.add_argument("manifest", type=Path)
    verify_parser = commands.add_parser("verify")
    verify_parser.add_argument("--signature", required=True, type=Path)
    verify_parser.add_argument("manifest", type=Path)
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    try:
        if args.command == "check-key":
            load_signing_key(args.key_file)
        elif args.command == "sign":
            print(f"signed {args.manifest} -> {sign(args.manifest, args.key_file)}")
        else:
            verify(args.manifest, args.signature)
    except (SignatureError, OSError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
