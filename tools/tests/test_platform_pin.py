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
"""tools/platform_pin.py: the client's declared platform pin and its checks."""

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import platform_pin  # noqa: E402 - path inserted just above


def _pin(tmp_path: Path, **overrides) -> Path:
    pin = {
        "public_api_major": 1,
        "platform_package": "artalized",
        "platform_version": "0.1.0",
        "package_index": "https://test.pypi.org/simple/",
        **overrides,
    }
    path = tmp_path / "platform-pin.json"
    path.write_text(json.dumps(pin), encoding="utf-8")
    return path


def _dart(tmp_path: Path, major: int) -> Path:
    path = tmp_path / "public_api_version.dart"
    path.write_text(f"/// doc\nconst int kClientPublicApiMajor = {major};\n", encoding="utf-8")
    return path


def test_the_repository_pin_agrees_with_the_dart_declaration():
    platform_pin.check_declaration(platform_pin.load_pin())


def test_a_drifted_dart_declaration_is_refused_naming_both(tmp_path):
    pin = platform_pin.load_pin(_pin(tmp_path))
    with pytest.raises(platform_pin.PinError) as raised:
        platform_pin.check_declaration(pin, _dart(tmp_path, 2))
    assert "(2)" in str(raised.value) and "(1)" in str(raised.value)


def test_a_pin_missing_a_field_is_refused(tmp_path):
    path = tmp_path / "platform-pin.json"
    path.write_text(json.dumps({"public_api_major": 1}), encoding="utf-8")
    with pytest.raises(platform_pin.PinError, match="platform_version"):
        platform_pin.load_pin(path)


def test_the_pin_names_a_published_index_not_a_checkout():
    pin = platform_pin.load_pin()
    assert pin["package_index"].startswith("https://")
    assert pin["package_index"] == "https://pypi.org/simple/"


class _FakeDistribution:
    def __init__(self, direct_url):
        self._direct_url = direct_url

    def read_text(self, name):
        return self._direct_url if name == "direct_url.json" else None


@pytest.mark.parametrize(
    ("direct_url", "local"),
    [
        (None, False),
        (json.dumps({"url": "https://files.example/artalized.whl", "archive_info": {}}), False),
        (json.dumps({"url": "file:///src/artalized", "dir_info": {"editable": True}}), True),
        (json.dumps({"url": "file:///src/artalized", "dir_info": {}}), True),
    ],
)
def test_a_checkout_install_is_told_apart_from_an_index_install(direct_url, local):
    assert platform_pin._installed_from_local_directory(_FakeDistribution(direct_url)) is local


def test_sync_copies_drifted_fixtures_and_leaves_client_only_ones(tmp_path):
    source, target = tmp_path / "package", tmp_path / "client"
    source.mkdir()
    target.mkdir()
    (source / "skill_wire.json").write_text('{"new": true}', encoding="utf-8")
    (source / "run_usage_wire.json").write_text("{}", encoding="utf-8")
    (target / "run_usage_wire.json").write_text("{}", encoding="utf-8")
    (target / "discovery_document_wire.json").write_text('{"client": "own"}', encoding="utf-8")

    assert platform_pin.sync_fixtures(source, target, check_only=True) == ["skill_wire.json"]
    assert not (target / "skill_wire.json").exists()
    assert platform_pin.sync_fixtures(source, target) == ["skill_wire.json"]
    assert (target / "skill_wire.json").read_text(encoding="utf-8") == '{"new": true}'
    assert (target / "discovery_document_wire.json").read_text(encoding="utf-8") == '{"client": "own"}'
    assert platform_pin.sync_fixtures(source, target, check_only=True) == []
