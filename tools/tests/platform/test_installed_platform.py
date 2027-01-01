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
"""The installed, published platform package is the one the client pins.

These run in scripts/check.sh after it installs the pinned `artalized` distribution from the
package index. They fail when the installed package serves another public API major
or when the client's copies of the server-captured wire fixtures drifted from it.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

import platform_pin  # noqa: E402 - path inserted just above


def test_installed_package_is_the_pinned_published_one():
    platform_pin.check_installed(platform_pin.load_pin())


def test_client_wire_fixtures_match_the_installed_package():
    drifted = platform_pin.sync_fixtures(platform_pin.installed_fixture_dir(), check_only=True)
    assert drifted == [], f"run tools/platform_pin.py sync-fixtures: {drifted}"
