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
"""Behaviour tests for linux/launcher/ (REQ-PLATFORM-081 AC-004).

install-version.sh puts a version beside the installed one; launcher.sh starts it and goes back
when it does not report a start. Both run against a throwaway prefix, HOME and data directory
with stand-in executables, never the owner's installed client.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

_LAUNCHER_DIR = Path(__file__).resolve().parents[2] / "linux" / "launcher"

# Every stand-in logs its version, the version it is told has failed, and its arguments.
_LOG_START = """#!/bin/sh
echo "{version}|${{ARTALIZED_UI_FAILED_VERSION:-}}|$*" >> "$START_LOG"
"""
_REPORTS = 'if [ -n "${ARTALIZED_UI_START_REPORT:-}" ]; then : > "$ARTALIZED_UI_START_REPORT"; fi\n'
_REPORTS_THEN_FAILS = _REPORTS + "sleep 1\nexit 7\n"
_EXITS_AT_ONCE = "exit 3\n"
_NEVER_REPORTS = 'echo $$ > "$START_LOG.pid"\nexec sleep 60\n'


class Installation:
    """A throwaway client installation."""

    def __init__(self, scratch: Path) -> None:
        self.scratch = scratch
        # A space, because a home directory may hold one.
        self.root = scratch / "my apps" / "artalized-ui"
        self.log = scratch / "starts.log"
        self.desktop_file = scratch / "data" / "applications" / "com.artalized.artalized_ui.desktop"
        self.environment = {
            "PATH": os.environ["PATH"],
            "HOME": str(scratch / "home"),
            "XDG_DATA_HOME": str(scratch / "data"),
            "START_LOG": str(self.log),
            "ARTALIZED_UI_START_TIMEOUT": "2",
        }

    def bundle(self, version: str, behaviour: str = _REPORTS) -> Path:
        bundle = self.scratch / "builds" / version
        write_bundle(bundle, version, behaviour)
        return bundle

    def install(self, bundle: Path, *running: Path) -> None:
        script = bundle / "share" / "artalized-ui" / "install-version.sh"
        subprocess.run(
            [str(script), str(self.root), str(bundle), *map(str, running)],
            env=self.environment,
            check=True,
            timeout=30,
        )

    def start(self, *arguments: str) -> int:
        return subprocess.run(
            [str(self.root / "artalized_ui"), *arguments], env=self.environment, check=False, timeout=30
        ).returncode

    @property
    def starts(self) -> list[str]:
        return self.log.read_text().splitlines() if self.log.exists() else []

    @property
    def versions(self) -> set[str]:
        directory = self.root / "versions"
        return {entry.name for entry in directory.iterdir()} if directory.is_dir() else set()

    @property
    def current(self) -> str | None:
        link = self.root / "current"
        return Path(os.readlink(link)).name if link.is_symlink() else None


def write_bundle(bundle: Path, version: str, behaviour: str) -> None:
    """Lay down a release bundle whose executable is a stand-in."""
    for directory in ("lib", "data/flutter_assets", "share/applications", "share/artalized-ui"):
        (bundle / directory).mkdir(parents=True)
    icon = bundle / "share/icons/hicolor/256x256/apps/artalized_ui.png"
    icon.parent.mkdir(parents=True)
    icon.write_text("icon")
    executable = bundle / "artalized_ui"
    executable.write_text(_LOG_START.format(version=version) + behaviour)
    executable.chmod(0o755)
    (bundle / "lib" / "libapp.so").write_text(version)
    name, _, build = version.partition("+")
    (bundle / "data/flutter_assets/version.json").write_text(
        json.dumps({"app_name": "artalized_ui", "version": name, "build_number": build}, separators=(",", ":"))
    )
    (bundle / "share/applications/com.artalized.artalized_ui.desktop").write_text(
        "[Desktop Entry]\nExec=artalized_ui\nIcon=artalized_ui\n"
    )
    for script in ("launcher.sh", "install-version.sh"):
        shutil.copy(_LAUNCHER_DIR / script, bundle / "share/artalized-ui" / script)


@pytest.fixture
def installation(tmp_path: Path) -> Installation:
    return Installation(tmp_path)


def test_a_first_install_starts_through_the_launcher(installation):
    installation.install(installation.bundle("0.1.0+1"))

    assert installation.start("--flag", "two words") == 0

    assert installation.starts == ["0.1.0+1||--flag two words"]
    assert installation.current == "0.1.0+1"
    assert f'Exec="{installation.root}/artalized_ui"' in installation.desktop_file.read_text().splitlines()
    assert "Exec=artalized_ui" not in installation.desktop_file.read_text().splitlines()


def test_a_version_that_reports_a_start_is_kept_with_one_previous_version(installation):
    for version in ("0.1.0+1", "0.2.0+2", "0.3.0+3"):
        installation.install(installation.bundle(version))
        installation.start()
        assert installation.current == version

    assert installation.versions == {"0.2.0+2", "0.3.0+3"}


def test_the_previous_version_stays_until_the_new_one_has_started(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    installation.install(installation.bundle("0.2.0+2"))

    assert installation.versions == {"0.1.0+1", "0.2.0+2"}


@pytest.mark.parametrize("behaviour", [_EXITS_AT_ONCE, _NEVER_REPORTS], ids=["exits-at-once", "never-reports"])
def test_a_version_that_does_not_start_gives_way_to_the_previous_one(installation, behaviour):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    installation.install(installation.bundle("0.2.0+2", behaviour))

    assert installation.start("--flag") == 0

    assert installation.starts[1:] == ["0.2.0+2||--flag", "0.1.0+1|0.2.0+2|--flag"]
    assert installation.current == "0.1.0+1"
    assert installation.versions == {"0.1.0+1"}
    pid_file = Path(f"{installation.log}.pid")
    if pid_file.exists():
        assert not Path(f"/proc/{pid_file.read_text().strip()}").exists(), "the hanging version must be stopped"

    # The failure is told once, and the version put back is not on trial.
    installation.start()
    assert installation.starts[-1] == "0.1.0+1||"


def test_a_version_that_cannot_be_executed_gives_way_too(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    broken = installation.bundle("0.2.0+2")
    (broken / "artalized_ui").write_bytes(b"\x7fELF not a program")
    installation.install(broken)

    assert installation.start() == 0
    assert installation.current == "0.1.0+1"


def test_a_failure_after_the_start_was_reported_does_not_go_back(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    installation.install(installation.bundle("0.2.0+2", _REPORTS_THEN_FAILS))

    assert installation.start() == 7
    assert installation.start() == 7
    assert installation.current == "0.2.0+2"


def test_an_installation_without_version_directories_becomes_the_previous_version(installation):
    write_bundle(installation.root, "0.1.0+1", _REPORTS)
    installation.install(installation.bundle("0.2.0+2", _EXITS_AT_ONCE))

    assert installation.start() == 0
    assert installation.starts == ["0.2.0+2||", "0.1.0+1|0.2.0+2|"]

    installation.install(installation.bundle("0.3.0+3"))
    installation.start()
    assert installation.versions == {"0.1.0+1", "0.3.0+3"}
    assert not (installation.root / "lib").exists(), "the old flat copy is removed after a good start"


def test_a_client_running_from_an_unpacked_archive_is_copied_in_as_the_previous_version(installation):
    running = installation.bundle("0.1.0+1")
    installation.install(installation.bundle("0.2.0+2", _EXITS_AT_ONCE), running)

    assert installation.start() == 0
    assert installation.current == "0.1.0+1"
    assert running.is_dir()


def test_installing_the_same_version_again_replaces_it(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    rebuilt = installation.scratch / "rebuilt"
    write_bundle(rebuilt, "0.1.0+1", 'echo rebuilt >> "$START_LOG"\n' + _REPORTS)
    installation.install(rebuilt)

    assert installation.start() == 0
    assert installation.starts[-1] == "rebuilt"
    assert installation.versions == {"0.1.0+1"}


def test_the_launcher_is_renewed_only_by_a_version_that_started(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    launcher = installation.root / "artalized_ui"
    for version, behaviour, is_renewed in (("0.2.0+2", _EXITS_AT_ONCE, False), ("0.3.0+3", _REPORTS, True)):
        bundle = installation.bundle(version, behaviour)
        with (bundle / "share/artalized-ui/launcher.sh").open("a") as script:
            script.write(f"# {version}\n")
        installation.install(bundle)
        installation.start()
        assert (f"# {version}" in launcher.read_text()) is is_renewed


def test_a_second_window_that_closes_early_does_not_undo_a_reported_start(installation):
    installation.install(installation.bundle("0.1.0+1"))
    installation.start()
    # The first window reports; the second exits without a report once the first has.
    installation.install(
        installation.bundle(
            "0.2.0+2",
            'if [ "$1" = first ]; then sleep 0.5; ' + _REPORTS.strip() + "; sleep 1; else sleep 1.2; fi\n",
        )
    )
    first = subprocess.Popen([str(installation.root / "artalized_ui"), "first"], env=installation.environment)
    installation.start("second")

    assert first.wait(timeout=30) == 0
    assert installation.current == "0.2.0+2"
