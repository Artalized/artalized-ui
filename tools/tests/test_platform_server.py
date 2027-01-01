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

"""tools/platform_server.py: the installed server is started on the port it was given."""

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import platform_server  # noqa: E402 - path inserted just above


def test_the_server_config_pins_port_database_and_workspace_under_the_state_dir(tmp_path, monkeypatch):
    state_dir = tmp_path / "platform-server"
    monkeypatch.setattr(platform_server, "STATE_DIR", state_dir)
    monkeypatch.setattr(platform_server, "SERVER_DEV_JSON", state_dir / ".artalized" / "dev.json")

    platform_server.write_server_config(18931)

    config = json.loads((state_dir / ".artalized" / "dev.json").read_text(encoding="utf-8"))
    assert config == {
        "port": 18931,
        "state_db_path": str(state_dir / "state.db"),
        "workspace_path": str(state_dir / "workspace"),
    }


def test_the_server_config_never_lands_in_the_checkout():
    assert platform_server.SERVER_DEV_JSON.is_relative_to(platform_server.STATE_DIR)
    assert platform_server.SERVER_DEV_JSON != platform_server.DEV_JSON
