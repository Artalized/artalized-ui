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
"""scripts/release_manifest.py: the artalized.com latest-release manifest."""

import importlib.util
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

import pytest

_SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "release_manifest.py"
_spec = importlib.util.spec_from_file_location("release_manifest", _SCRIPT)
release_manifest = importlib.util.module_from_spec(_spec)
sys.modules["release_manifest"] = release_manifest
_spec.loader.exec_module(release_manifest)

_NOW = datetime(2026, 12, 3, 12, 0, tzinfo=timezone.utc)


def _dist(tmp_path: Path, build: str = "0.2.0+5", suffixes=("linux-x64.tar.gz", "android.apk", "web.tar.gz")) -> Path:
    dist = tmp_path / "dist"
    dist.mkdir()
    for suffix in suffixes:
        (dist / f"artalized_ui-{build}-{suffix}").write_bytes(suffix.encode())
    return dist


def test_manifest_points_every_asset_at_the_versioned_downloads_path(tmp_path):
    manifest = release_manifest.build_manifest(_dist(tmp_path), "v0.2.0", now=_NOW)

    assert manifest["version"] == "0.2.0"
    assert manifest["build"] == "0.2.0+5"
    assert manifest["release_url"] == "https://artalized.com/downloads/client/v0.2.0/"
    assert manifest["published_at"] == "2026-12-03T12:00:00Z"
    assert {asset["platform"] for asset in manifest["assets"]} == {"linux", "android", "web"}
    for asset in manifest["assets"]:
        assert asset["url"].startswith("https://artalized.com/downloads/client/v0.2.0/artalized_ui-0.2.0%2B5-")
        assert len(asset["sha256"]) == 64


def test_manifest_carries_the_pinned_public_api_major(tmp_path):
    pin = json.loads((_SCRIPT.parents[1] / "platform-pin.json").read_text(encoding="utf-8"))
    manifest = release_manifest.build_manifest(_dist(tmp_path), "v0.2.0", now=_NOW)
    assert manifest["public_api_major"] == pin["public_api_major"]


@pytest.mark.parametrize("tag", ["0.2.0", "v0.2", "ui-v0.2.0"])
def test_a_malformed_tag_is_refused(tmp_path, tag):
    with pytest.raises(release_manifest.ManifestError, match="vX.Y.Z"):
        release_manifest.build_manifest(_dist(tmp_path), tag)


def test_a_package_of_another_version_is_refused(tmp_path):
    with pytest.raises(release_manifest.ManifestError, match="not version 0.3.0"):
        release_manifest.build_manifest(_dist(tmp_path), "v0.3.0")


def test_an_empty_dist_is_refused(tmp_path):
    (tmp_path / "dist").mkdir()
    with pytest.raises(release_manifest.ManifestError, match="no artalized_ui"):
        release_manifest.build_manifest(tmp_path / "dist", "v0.2.0")


def test_outputs_are_latest_json_and_checksums(tmp_path):
    manifest = release_manifest.build_manifest(_dist(tmp_path), "v0.2.0", now=_NOW)
    release_manifest.write_outputs(manifest, tmp_path / "out")

    assert json.loads((tmp_path / "out" / "latest.json").read_text()) == manifest
    sums = (tmp_path / "out" / "SHA256SUMS").read_text().splitlines()
    assert len(sums) == 3 and all("  artalized_ui-0.2.0+5-" in line for line in sums)
