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

"""`ui_driver.scroll_into_view` reaches rows a lazily-built list has not mounted.

flutter_driver's `scrollIntoView` can only act on a mounted element, so a row
beyond the viewport and cache extent of a `ListView.builder` times out. These
tests simulate such a list (a window of mounted rows that moves when the driver
drags it) and assert the driver scrolls until the row mounts, takes no extra
scroll for an already-mounted row, and fails explicitly for a row that does not
exist.
"""

import importlib.util
import json
import sys
from pathlib import Path

import pytest

DRIVER_PATH = Path(__file__).resolve().parents[2] / "tools" / "mcp" / "ui_driver.py"

LIST_KEY = "available-list"
ROW_COUNT = 30
MOUNTED_WINDOW = 6
ROWS_PER_PASS = 2


def _load_driver_module():
    """Import `tools/mcp/ui_driver.py` by path; it is a script, not a package."""
    sys.path.insert(0, str(DRIVER_PATH.parent))
    spec = importlib.util.spec_from_file_location("ui_driver_under_test", DRIVER_PATH)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture(scope="module")
def ui_driver():
    return _load_driver_module()


@pytest.fixture
def fake_driver(ui_driver):
    class FakeLazyListDriver(ui_driver.McpUiDriver):
        """A driver whose only widgets are a keyed ListView and its mounted rows."""

        def __init__(self, first_mounted_row: int = 0) -> None:
            self._command_timeout_ms = 10000
            self.offset = first_mounted_row
            self.pans: list[tuple[str, float]] = []
            self.commands: list[str] = []

        def _mounted_rows(self) -> list[str]:
            last = min(self.offset + MOUNTED_WINDOW, ROW_COUNT)
            return [f"row-{index}" for index in range(self.offset, last)]

        def wait_for(self, finder, timeout_ms=None):
            key = finder["keyValueString"]
            if key != LIST_KEY and key not in self._mounted_rows():
                raise ui_driver.UiDriverError(f"timed out waiting for {key}")
            return {}

        def widget_keys(self):
            return sorted({LIST_KEY, *self._mounted_rows()})

        def widget_tree(self, summary_only=True):
            return json.dumps(
                {
                    "description": "[root]",
                    "children": [
                        {"description": "Column", "widgetRuntimeType": "Column"},
                        {
                            "description": f"ListView-[<'{LIST_KEY}'>]",
                            "widgetRuntimeType": "ListView",
                        },
                    ],
                }
            )

        def pan(self, finder, dx, dy, duration_ms=300, frequency=60, timeout_ms=None):
            self.pans.append((finder["keyValueString"], dy))
            moved = ROWS_PER_PASS if dy < 0 else -ROWS_PER_PASS
            self.offset = max(0, min(ROW_COUNT - MOUNTED_WINDOW, self.offset + moved))
            return {}

        def driver(self, command, arguments=None, timeout_ms=None):
            self.commands.append(command)
            return {}

    return FakeLazyListDriver


def test_mounted_row_takes_the_fast_path_without_scrolling(ui_driver, fake_driver):
    driver = fake_driver()

    result = driver.scroll_into_view(ui_driver.by_key("row-1"))

    assert result == {}
    assert driver.pans == []
    assert driver.commands == ["scrollIntoView"]


def test_unmounted_row_is_scrolled_to_then_aligned(ui_driver, fake_driver):
    driver = fake_driver()

    result = driver.scroll_into_view(ui_driver.by_key("row-20"))

    assert result == {}
    assert driver.pans, "the driver must drag the list to mount the row"
    assert {key for key, _ in driver.pans} == {LIST_KEY}
    assert all(dy < 0 for _, dy in driver.pans)
    assert driver.commands == ["scrollIntoView"]


def test_row_above_the_current_offset_is_found_on_the_reverse_sweep(ui_driver, fake_driver):
    driver = fake_driver(first_mounted_row=ROW_COUNT - MOUNTED_WINDOW)

    driver.scroll_into_view(ui_driver.by_key("row-2"))

    assert any(dy > 0 for _, dy in driver.pans)
    assert driver.commands == ["scrollIntoView"]


def test_missing_row_fails_with_a_bounded_explicit_error(ui_driver, fake_driver):
    driver = fake_driver()

    with pytest.raises(ui_driver.UiDriverError, match="never mounted"):
        driver.scroll_into_view(ui_driver.by_key("row-does-not-exist"))

    assert len(driver.pans) <= ui_driver.MAX_SCROLL_PASSES
    assert driver.commands == []


def test_explicit_scrollable_is_dragged_instead_of_auto_discovery(ui_driver, fake_driver):
    driver = fake_driver()

    driver.scroll_into_view(ui_driver.by_key("row-12"), scrollable=ui_driver.by_key(LIST_KEY))

    assert {key for key, _ in driver.pans} == {LIST_KEY}


def test_auto_discovery_finds_only_keyed_lazy_scrollables(fake_driver):
    assert fake_driver()._lazy_scrollable_finders() == [
        {"finderType": "ByValueKey", "keyValueString": LIST_KEY, "keyValueType": "String"}
    ]


def test_cli_within_key_is_parsed(ui_driver):
    args = ui_driver._build_parser().parse_args(
        ["scroll-into-view", "--key", "row-3", "--within-key", LIST_KEY]
    )

    assert args.within_key == LIST_KEY
