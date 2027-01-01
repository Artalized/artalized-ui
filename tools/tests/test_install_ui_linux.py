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

"""Behaviour tests for scripts/install-ui-linux.sh (REQ-CI-010, installer criteria).

The installer builds the Flutter client, which needs GOOGLE_CLIENT_SECRET or the sign-in screen
reports a misconfigured build. These tests run a copy of the script against a fake `flutter` on
PATH and a throwaway HOME, so nothing is built and no real secret is read. They pin three things:
where the secret is looked up, that a missing secret stops the install with a message naming both
files, and that the secret value never reaches the installer's output or Flutter's command line.
The last tests cover where the bundle goes (REQ-PLATFORM-081); test_linux_launcher.py covers the
scripts in linux/launcher/ themselves.
"""

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

_REPO_ROOT = Path(__file__).resolve().parents[2]
_INSTALLER = _REPO_ROOT / "scripts" / "install-ui-linux.sh"
_LAUNCHER_DIR = _REPO_ROOT / "linux" / "launcher"
_SECRET = "GOCSPX-test-secret-value-1234"

# The fake records every argument it receives, then lays down the release bundle the installer
# stages, so the run proceeds through staging exactly as a real build would.
_FAKE_FLUTTER = """#!/usr/bin/env bash
printf '%s\\n' "$@" > "${FAKE_FLUTTER_ARGS}"
bundle="${PWD}/build/linux/x64/release/bundle"
mkdir -p "${bundle}/share/icons/hicolor/256x256/apps" "${bundle}/share/applications" \\
    "${bundle}/share/artalized-ui" "${bundle}/data/flutter_assets"
cp "${FAKE_LAUNCHER_DIR}"/*.sh "${bundle}/share/artalized-ui/"
printf '{"version":"0.2.0","build_number":"7"}' > "${bundle}/data/flutter_assets/version.json"
printf '#!/usr/bin/env bash\\n' > "${bundle}/artalized_ui"
chmod +x "${bundle}/artalized_ui"
: > "${bundle}/share/icons/hicolor/256x256/apps/artalized_ui.png"
printf '[Desktop Entry]\\nExec=artalized_ui\\n' > "${bundle}/share/applications/com.artalized.artalized_ui.desktop"
"""


@pytest.fixture
def sandbox(tmp_path: Path) -> dict:
    """A repo-shaped tree holding a copy of the installer, plus a fake HOME and flutter."""
    repo = tmp_path / "repo"
    (repo / "scripts").mkdir(parents=True)
    shutil.copy(_INSTALLER, repo / "scripts" / "install-ui-linux.sh")

    home = tmp_path / "home"
    (home / ".artalized").mkdir(parents=True)

    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    fake_flutter = fake_bin / "flutter"
    fake_flutter.write_text(_FAKE_FLUTTER)
    fake_flutter.chmod(0o755)

    return {"repo": repo, "home": home, "bin": fake_bin, "args": tmp_path / "flutter-args.txt"}


def _run_installer(sandbox: dict, *arguments: str) -> subprocess.CompletedProcess:
    environment = {
        "PATH": f"{sandbox['bin']}:{os.environ['PATH']}",
        "HOME": str(sandbox["home"]),
        "XDG_DATA_HOME": str(sandbox["home"] / "data"),
        "ARTALIZED_UI_PREFIX": str(sandbox["home"] / "opt"),
        "FAKE_FLUTTER_ARGS": str(sandbox["args"]),
        "FAKE_LAUNCHER_DIR": str(_LAUNCHER_DIR),
    }
    return subprocess.run(
        ["bash", str(sandbox["repo"] / "scripts" / "install-ui-linux.sh"), *arguments],
        env=environment,
        capture_output=True,
        text=True,
        check=False,
    )


def _write_env_file(path: Path, secret: str) -> None:
    path.write_text(json.dumps({"GOOGLE_CLIENT_SECRET": secret}))


def _flutter_arguments(sandbox: dict) -> list[str]:
    return sandbox["args"].read_text().splitlines()


def test_shared_env_file_secret_is_passed_to_the_build_as_a_define_file(sandbox):
    shared_file = sandbox["home"] / ".artalized" / "dev.env.json"
    _write_env_file(shared_file, _SECRET)

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert f"--dart-define-from-file={shared_file}" in _flutter_arguments(sandbox)


def test_checkout_env_file_is_the_fallback_when_the_shared_file_is_absent(sandbox):
    checkout_file = sandbox["repo"] / "dev.env.json"
    _write_env_file(checkout_file, _SECRET)

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert f"--dart-define-from-file={checkout_file}" in _flutter_arguments(sandbox)


def test_shared_env_file_wins_over_the_checkout_file(sandbox):
    shared_file = sandbox["home"] / ".artalized" / "dev.env.json"
    _write_env_file(shared_file, _SECRET)
    _write_env_file(sandbox["repo"] / "dev.env.json", "GOCSPX-other")

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert f"--dart-define-from-file={shared_file}" in _flutter_arguments(sandbox)


def test_placeholder_in_the_shared_file_falls_through_to_the_checkout_file(sandbox):
    _write_env_file(sandbox["home"] / ".artalized" / "dev.env.json", "paste-google-oauth-desktop-client-secret-here")
    checkout_file = sandbox["repo"] / "dev.env.json"
    _write_env_file(checkout_file, _SECRET)

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert f"--dart-define-from-file={checkout_file}" in _flutter_arguments(sandbox)


def test_missing_secret_stops_before_building_and_names_both_files(sandbox):
    result = _run_installer(sandbox)

    assert result.returncode != 0
    assert str(sandbox["home"] / ".artalized" / "dev.env.json") in result.stderr
    assert str(sandbox["repo"] / "dev.env.json") in result.stderr
    assert not sandbox["args"].exists(), "flutter must not run without the secret"


def test_secret_value_never_reaches_output_or_the_flutter_command_line(sandbox):
    _write_env_file(sandbox["home"] / ".artalized" / "dev.env.json", _SECRET)

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert _SECRET not in result.stdout
    assert _SECRET not in result.stderr
    assert all(_SECRET not in argument for argument in _flutter_arguments(sandbox))


def test_missing_secret_message_does_not_echo_a_placeholder_value(sandbox):
    _write_env_file(sandbox["home"] / ".artalized" / "dev.env.json", "paste-me")

    result = _run_installer(sandbox)

    assert result.returncode != 0
    assert "paste-me" not in result.stderr


def test_the_bundle_goes_beside_an_existing_installation_that_is_moved_over(sandbox):
    _write_env_file(sandbox["home"] / ".artalized" / "dev.env.json", _SECRET)
    root = sandbox["home"] / "opt"
    (root / "lib").mkdir(parents=True)
    (root / "lib" / "libapp.so").write_text("old")
    (root / "artalized_ui").write_text("old")
    (root / "data" / "flutter_assets").mkdir(parents=True)
    (root / "data" / "flutter_assets" / "version.json").write_text('{"version":"0.1.0","build_number":"3"}')

    result = _run_installer(sandbox)

    assert result.returncode == 0, result.stderr
    assert (root / "current").resolve() == root / "versions" / "0.2.0+7"
    assert (root / "versions" / "0.1.0+3" / "artalized_ui").read_text() == "old"
    entry = sandbox["home"] / "data" / "applications" / "com.artalized.artalized_ui.desktop"
    assert f'Exec="{root}/artalized_ui"' in entry.read_text()
    assert (root / "artalized_ui").read_text() == (_LAUNCHER_DIR / "launcher.sh").read_text()


def test_uninstall_removes_every_version_and_the_menu_entry(sandbox):
    _write_env_file(sandbox["home"] / ".artalized" / "dev.env.json", _SECRET)
    assert _run_installer(sandbox).returncode == 0

    assert _run_installer(sandbox, "--uninstall").returncode == 0

    assert not (sandbox["home"] / "opt").exists()
    assert not list((sandbox["home"] / "data").rglob("*artalized*"))
