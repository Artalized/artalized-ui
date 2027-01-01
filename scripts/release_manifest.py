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
"""Write the artalized.com release manifest for one client release.

Client releases are downloaded from artalized.com, not from GitHub, so scripts/release.sh
uploads every packaged artifact to a versioned downloads path on artalized.com
(`/downloads/client/vX.Y.Z/<asset>`) and then replaces the small latest-release manifest
(`/downloads/client/latest.json`) that the site's download page reads. This script writes that
manifest, plus a SHA256SUMS file for the versioned directory, from the packaged artifacts. It
never uploads anything; scripts/release.sh does that with the deploy credential.

Usage:
    scripts/release_manifest.py --dist-dir DIR --tag vX.Y.Z --output-dir OUT
        [--base-url https://artalized.com/downloads/client]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote

DEFAULT_BASE_URL = "https://artalized.com/downloads/client"
REPO_ROOT = Path(__file__).resolve().parents[1]

# Package-name suffix (scripts/release-ui.py) -> the platform the download page groups it under.
_SUFFIX_PLATFORMS = {
    "linux-x64.tar.gz": "linux",
    "web.tar.gz": "web",
    "android.apk": "android",
    "android.aab": "android-bundle",
    "windows-x64.zip": "windows",
    "macos.zip": "macos",
    "ios.ipa": "ios",
}
_ASSET_RE = re.compile(r"^artalized_ui-(?P<build>\d+\.\d+\.\d+(?:\+\d+)?)-(?P<suffix>.+)$")
_TAG_RE = re.compile(r"^v(?P<version>\d+\.\d+\.\d+)$")


class ManifestError(Exception):
    """The packaged artifacts cannot be described as one release."""


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _public_api_major() -> int:
    pin = json.loads((REPO_ROOT / "platform-pin.json").read_text(encoding="utf-8"))
    return int(pin["public_api_major"])


def build_manifest(dist_dir: Path, tag: str, base_url: str = DEFAULT_BASE_URL, now: datetime | None = None) -> dict:
    """Describe every artalized_ui-* package in dist_dir as the release `tag`."""
    tag_match = _TAG_RE.match(tag)
    if tag_match is None:
        raise ManifestError(f"tag {tag!r} is not vX.Y.Z")
    version = tag_match.group("version")
    release_url = f"{base_url.rstrip('/')}/{tag}/"
    assets, builds = [], set()
    for path in sorted(dist_dir.iterdir()):
        match = _ASSET_RE.match(path.name)
        if not path.is_file() or match is None:
            continue
        if match.group("suffix") not in _SUFFIX_PLATFORMS:
            raise ManifestError(f"unknown package {path.name}")
        if match.group("build").partition("+")[0] != version:
            raise ManifestError(f"{path.name} is not version {version}")
        builds.add(match.group("build"))
        assets.append(
            {
                "platform": _SUFFIX_PLATFORMS[match.group("suffix")],
                "name": path.name,
                "url": release_url + quote(path.name),
                "sha256": _sha256(path),
                "size": path.stat().st_size,
            }
        )
    if not assets:
        raise ManifestError(f"no artalized_ui-* packages in {dist_dir}")
    if len(builds) != 1:
        raise ManifestError(f"packages disagree on the build: {sorted(builds)}")
    published = (now or datetime.now(timezone.utc)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {
        "version": version,
        "build": builds.pop(),
        "tag": tag,
        "published_at": published,
        "release_url": release_url,
        "public_api_major": _public_api_major(),
        "assets": assets,
    }


def write_outputs(manifest: dict, output_dir: Path) -> None:
    """Write latest.json and SHA256SUMS (the versioned directory's checksum list)."""
    output_dir.mkdir(parents=True, exist_ok=True)
    (output_dir / "latest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    sums = "".join(f"{asset['sha256']}  {asset['name']}\n" for asset in manifest["assets"])
    (output_dir / "SHA256SUMS").write_text(sums, encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist-dir", required=True, type=Path)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--base-url", default=DEFAULT_BASE_URL)
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    try:
        manifest = build_manifest(args.dist_dir, args.tag, args.base_url)
    except ManifestError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1
    write_outputs(manifest, args.output_dir)
    print(f"{len(manifest['assets'])} asset(s) for {manifest['tag']} at {manifest['release_url']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
