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

"""Static guard: the widget keys tools/mcp/verify_ui_drive.py taps exist in lib/.

The MCP drive check only runs against a launched app, so a renamed widget key
surfaces there as a navigation timeout. This test reads the script's fixed key
constants (via `ast`, without importing its launcher dependencies) and requires
each one to be declared as a literal `Key('...')` somewhere under lib/.
"""

import ast
import re
from pathlib import Path

import pytest

_REPO_ROOT = Path(__file__).resolve().parents[2]
_SCRIPT = _REPO_ROOT / "tools" / "mcp" / "verify_ui_drive.py"
_UI_LIB = _REPO_ROOT / "lib"

# Row keys are built per pipeline id (`available-${pipeline.id}`), and the
# missing-row key is deliberately absent, so neither is a literal Key in lib/.
_DYNAMIC_KEY_CONSTANTS = {"FIRST_ROW_KEY", "OFFSCREEN_ROW_KEY", "MISSING_ROW_KEY"}


def _fixed_key_constants() -> dict[str, str]:
    tree = ast.parse(_SCRIPT.read_text(encoding="utf-8"))
    constants: dict[str, str] = {}
    for node in tree.body:
        if not isinstance(node, ast.Assign) or len(node.targets) != 1:
            continue
        target = node.targets[0]
        if not isinstance(target, ast.Name) or not target.id.endswith("_KEY"):
            continue
        if target.id in _DYNAMIC_KEY_CONSTANTS:
            continue
        if isinstance(node.value, ast.Constant) and isinstance(node.value.value, str):
            constants[target.id] = node.value.value
    return constants


def _declared_ui_keys() -> set[str]:
    pattern = re.compile(r"""Key\(\s*'([^'$]+)'\s*\)""")
    declared: set[str] = set()
    for dart_file in _UI_LIB.rglob("*.dart"):
        declared.update(pattern.findall(dart_file.read_text(encoding="utf-8")))
    return declared


_CONSTANTS = _fixed_key_constants()


def test_script_declares_fixed_key_constants() -> None:
    assert _CONSTANTS, "no *_KEY string constants parsed from verify_ui_drive.py"


@pytest.mark.parametrize("name", sorted(_CONSTANTS))
def test_key_constant_exists_in_ui(name: str) -> None:
    value = _CONSTANTS[name]
    assert value in _declared_ui_keys(), (
        f"{name} = '{value}' is not declared as a Key in lib/; "
        "the MCP drive check would time out waiting for it."
    )
