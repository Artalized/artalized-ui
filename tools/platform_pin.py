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
"""The platform version this client pins, and the checks that keep it honest.

`platform-pin.json` at the repository root is the client's declaration of the platform it
builds against:

- `public_api_major`: the public add-on API major the client speaks -- the compatibility
  contract. `lib/src/config/public_api_version.dart`'s `kClientPublicApiMajor` must equal it.
- `platform_package` / `platform_version` / `package_index`: the published `artalized`
  distribution the integration tests install (from PyPI), never a platform checkout.
- `platform_repository`: the public platform repository whose `v<platform_version>` tag holds
  the pipeline corpus the parser tests read (test/support/platform_corpus.dart).

Subcommands:
  show FIELD             print one field of the pin (for scripts/check.sh)
  check-declaration      kClientPublicApiMajor equals the pinned major
  check-installed        the pinned distribution is installed from an index and speaks the major
  check-server URL       a running server's discovery document reports the pinned major
  sync-fixtures [--check]  copy (or compare) the server-captured wire fixtures of the installed
                         platform package into integration_test/fixtures/

Stdlib only, so it runs under any Python 3.12 that has the published package installed.
"""

from __future__ import annotations

import argparse
import filecmp
import importlib
import importlib.metadata
import json
import re
import shutil
import sys
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
PIN_PATH = REPO_ROOT / "platform-pin.json"
DART_DECLARATION_PATH = REPO_ROOT / "lib" / "src" / "config" / "public_api_version.dart"
CLIENT_FIXTURE_DIR = REPO_ROOT / "integration_test" / "fixtures"

_DART_MAJOR_RE = re.compile(r"^const int kClientPublicApiMajor\s*=\s*(\d+)\s*;\s*$", re.MULTILINE)
_REQUIRED_FIELDS = ("public_api_major", "platform_package", "platform_version", "package_index")


class PinError(Exception):
    """A pin check failed; the message says what disagrees and how to fix it."""


def load_pin(pin_path: Path = PIN_PATH) -> dict:
    """Read platform-pin.json and refuse it when a required field is missing."""
    pin = json.loads(pin_path.read_text(encoding="utf-8"))
    missing = [field for field in _REQUIRED_FIELDS if field not in pin]
    if missing:
        raise PinError(f"{pin_path.name} is missing {', '.join(missing)}")
    if not isinstance(pin["public_api_major"], int):
        raise PinError(f"{pin_path.name}: public_api_major must be an integer")
    return pin


def declared_dart_major(declaration_path: Path = DART_DECLARATION_PATH) -> int:
    match = _DART_MAJOR_RE.search(declaration_path.read_text(encoding="utf-8"))
    if match is None:
        raise PinError(f"no 'const int kClientPublicApiMajor = <N>;' line in {declaration_path}")
    return int(match.group(1))


def check_declaration(pin: dict, declaration_path: Path = DART_DECLARATION_PATH) -> str:
    dart_major = declared_dart_major(declaration_path)
    if dart_major != pin["public_api_major"]:
        raise PinError(
            f"kClientPublicApiMajor ({dart_major}) disagrees with platform-pin.json's "
            f"public_api_major ({pin['public_api_major']}) -- change both together"
        )
    return f"kClientPublicApiMajor = {dart_major} matches the pin"


def _installed_from_local_directory(distribution: importlib.metadata.Distribution) -> bool:
    """True when pip/uv recorded a local directory (a checkout) as the install source (PEP 610)."""
    direct_url = distribution.read_text("direct_url.json")
    if not direct_url:
        return False
    return "dir_info" in json.loads(direct_url)


def check_installed(pin: dict) -> str:
    """The pinned published distribution is installed, not a checkout, and speaks the major."""
    name, version = pin["platform_package"], pin["platform_version"]
    try:
        distribution = importlib.metadata.distribution(name)
    except importlib.metadata.PackageNotFoundError as error:
        raise PinError(
            f"{name} is not installed -- install it from the published index: "
            f"pip install --index-url {pin['package_index']} "
            f"--extra-index-url https://pypi.org/simple/ {name}=={version}"
        ) from error
    if distribution.version != version:
        raise PinError(f"installed {name} is {distribution.version}, the pin is {version}")
    if _installed_from_local_directory(distribution):
        raise PinError(f"{name} is installed from a local directory; the integration tests need the published package")
    public_api = importlib.import_module("artalized_server.public_api")
    if public_api.PUBLIC_API_MAJOR != pin["public_api_major"]:
        raise PinError(
            f"installed {name} {version} serves public API {public_api.PUBLIC_API_VERSION} "
            f"(major {public_api.PUBLIC_API_MAJOR}); the client pins major {pin['public_api_major']}"
        )
    return f"{name} {version} installed from a built distribution (not a checkout), public API {public_api.PUBLIC_API_VERSION}"


def check_server(pin: dict, url: str) -> str:
    """A running server's pre-authentication discovery document reports the pinned major."""
    try:
        with urllib.request.urlopen(f"{url.rstrip('/')}/api", timeout=10) as response:
            document = json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, OSError, ValueError) as error:
        raise PinError(f"cannot read the discovery document at {url}/api: {error}") from error
    major = document.get("public_api_major")
    if major != pin["public_api_major"]:
        raise PinError(f"server at {url} serves public API major {major}; the client pins {pin['public_api_major']}")
    return f"server at {url} serves public API {document.get('public_api_version')}"


def installed_fixture_dir() -> Path:
    return importlib.import_module("artalized_server.wire_fixtures").WIRE_FIXTURE_DIR


def sync_fixtures(source_dir: Path, target_dir: Path = CLIENT_FIXTURE_DIR, check_only: bool = False) -> list[str]:
    """Copy each server-captured `*_wire.json` into the client; with check_only, list the drift.

    Fixtures the client keeps on its own (no server-captured counterpart) are left alone.
    """
    drifted = []
    for source in sorted(source_dir.glob("*_wire.json")):
        target = target_dir / source.name
        if target.is_file() and filecmp.cmp(source, target, shallow=False):
            continue
        drifted.append(source.name)
        if not check_only:
            target_dir.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
    return drifted


def _parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Check the client's pinned platform version.")
    commands = parser.add_subparsers(dest="command", required=True)
    show = commands.add_parser("show", help="print one field of platform-pin.json")
    show.add_argument("field")
    commands.add_parser("check-declaration", help="kClientPublicApiMajor equals the pinned major")
    commands.add_parser("check-installed", help="the pinned published package is installed")
    server = commands.add_parser("check-server", help="a running server serves the pinned major")
    server.add_argument("url")
    sync = commands.add_parser("sync-fixtures", help="copy the installed package's wire fixtures")
    sync.add_argument("--check", action="store_true", help="only report drift; exit 1 when any")
    return parser.parse_args(argv)


def _run(args: argparse.Namespace) -> str:
    pin = load_pin()
    if args.command == "show":
        if args.field not in pin:
            raise PinError(f"platform-pin.json has no field {args.field!r}")
        return str(pin[args.field])
    if args.command == "check-declaration":
        return check_declaration(pin)
    if args.command == "check-installed":
        return check_installed(pin)
    if args.command == "check-server":
        return check_server(pin, args.url)
    drifted = sync_fixtures(installed_fixture_dir(), check_only=args.check)
    if args.check and drifted:
        raise PinError(
            "wire fixtures differ from the installed platform package: " + ", ".join(drifted)
            + " -- run tools/platform_pin.py sync-fixtures and commit the result"
        )
    return f"{len(drifted)} wire fixture(s) {'differ' if args.check else 'updated'}"


def main(argv: list[str] | None = None) -> int:
    try:
        print(_run(_parse_args(sys.argv[1:] if argv is None else argv)))
    except PinError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
