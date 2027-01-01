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
"""tools/house_style.py and scripts/release-house-style.sh: one source, its outputs and its release.

The release tests run the real script in a throwaway repository with stub `ssh`, `rsync` and
`curl`, so nothing leaves the machine.
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools"))

import house_style  # noqa: E402 - path inserted just above
import house_style_docs  # noqa: E402
from house_style_source import SourceError, changed_tokens, load, parse, token_leaves  # noqa: E402

TAG = f"v{load()['version']}"
_COPIED = (
    "house-style",
    "scripts/release-house-style.sh",
    "scripts/release.conf",
    "doc/house-style.md",
    "doc/assets/house-style.html",
    "lib/src/theme/house_style.g.dart",
    "LICENSE",
    *(f"tools/{path.name}" for path in (REPO_ROOT / "tools").glob("house_style*.py")),
)

# rsync copies into $PUBLISHED, and curl serves from it, so the published files are the uploaded ones.
_STUBS = {
    "ssh": 'echo "ssh $*" >> "$CALL_LOG"; [ -z "${SSH_FAILS:-}" ]',
    "rsync": 'echo "rsync $*" >> "$CALL_LOG"; for a in "$@"; do [ -d "$a" ] && cp "$a"* "$PUBLISHED/"; done; true',
    "curl": 'echo "curl $*" >> "$CALL_LOG"; cp "$PUBLISHED/$(basename "${@: -1}")" "$3"',
}


class Sandbox:
    def __init__(self, base: Path) -> None:
        self.repo = base / "repo"
        self.calls = base / "calls.log"
        self.calls.touch()
        self.published = base / "published"
        self.published.mkdir()
        for relative in _COPIED:
            target = self.repo / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            copy = shutil.copytree if (REPO_ROOT / relative).is_dir() else shutil.copy2
            copy(REPO_ROOT / relative, target)
        (self.repo / ".gitignore").write_text("/dist/\n__pycache__/\n", encoding="utf-8")
        self._stub(self.repo / "scripts" / "check.sh", 'echo "check.sh $*" >> "$CALL_LOG"')
        for name, body in _STUBS.items():
            self._stub(base / "bin" / name, body)
        self.environment = {
            "PATH": f"{base / 'bin'}{os.pathsep}{os.environ['PATH']}",
            "ARTALIZED_DEPLOY_HOST": "ssh.example.test",
            "ARTALIZED_DEPLOY_USER": "deploy",
            "ARTALIZED_HOUSE_STYLE_DEPLOY_ROOT": "/srv/downloads/house-style",
            "HOME": str(base),
            "CALL_LOG": str(self.calls),
            "PUBLISHED": str(self.published),
            "GIT_AUTHOR_NAME": "Test",
            "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test",
            "GIT_COMMITTER_EMAIL": "test@example.invalid",
        }
        self.git("init", "-q", "-b", "main")
        self.commit()

    @staticmethod
    def _stub(path: Path, body: str) -> None:
        path.parent.mkdir(exist_ok=True)
        path.write_text(f"#!/usr/bin/env bash\n{body}\n", encoding="utf-8")
        path.chmod(0o755)

    def git(self, *arguments: str) -> str:
        return subprocess.run(
            ["git", *arguments], cwd=self.repo, env=self.environment, capture_output=True, text=True, check=True
        ).stdout

    def commit(self) -> None:
        self.git("add", "-A")
        self.git("commit", "-q", "--allow-empty", "-m", "chore: sandbox")

    def edit_source(self, edit) -> None:
        path = self.repo / "house-style/tokens.json"
        source = json.loads(path.read_text(encoding="utf-8"))
        edit(source)
        path.write_text(json.dumps(source, indent=2) + "\n", encoding="utf-8")

    def release(self, *arguments: str, **environment: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            ["bash", "scripts/release-house-style.sh", *arguments],
            cwd=self.repo,
            env=self.environment | environment,
            capture_output=True,
            text=True,
            check=False,
        )

    def called(self) -> list[str]:
        return self.calls.read_text(encoding="utf-8").splitlines()


@pytest.fixture
def sandbox(tmp_path: Path) -> Sandbox:
    return Sandbox(tmp_path)


class TestRepository:
    def test_every_generated_file_and_document_agrees_with_the_source(self):
        assert house_style.check(REPO_ROOT) == []

    def test_the_source_covers_every_part_of_the_house_style(self):
        groups = {path.rsplit(".", 1)[0] for path in token_leaves(load())}
        colors = {"color.ramp", "color.status", "color.code", "color.kind"}
        assert colors | {"face", "type", "space", "radius", "icon"} <= groups
        for path, token in token_leaves(load()).items():
            if path.rsplit(".", 1)[0] in colors:
                assert {"dark", "light"} <= token.keys(), path

    def test_the_theme_files_hold_no_colour_or_icon_value_of_their_own(self):
        for path in (REPO_ROOT / "lib/src/theme").glob("*.dart"):
            if path.name != "house_style.g.dart":
                code = [line.split("//")[0] for line in path.read_text(encoding="utf-8").splitlines()]
                assert not [line for line in code if "Color(0x" in line or " Icons." in line], path.name


class TestCheck:
    @pytest.mark.parametrize("path", [house_style.DART_OUTPUT, house_style.CSS_OUTPUT])
    def test_an_edited_generated_file_is_stale(self, sandbox, path):
        generated = sandbox.repo / path
        generated.write_text(generated.read_text(encoding="utf-8") + "\n", encoding="utf-8")
        assert [problem for problem in house_style.check(sandbox.repo) if path in problem and "stale" in problem]

    def test_a_changed_token_makes_every_output_stale_until_generated(self, sandbox):
        def recolor(source):
            source["color"]["kind"]["tokens"]["agent"]["dark"] = "#123456"

        sandbox.edit_source(recolor)
        stale = " ".join(house_style.check(sandbox.repo))
        for path in (house_style.DART_OUTPUT, house_style.CSS_OUTPUT, house_style_docs.STYLE_GUIDE):
            assert path in stale
        house_style.generate(sandbox.repo)
        assert house_style.check(sandbox.repo) == []
        assert "agent: Color(0xFF123456)," in (sandbox.repo / house_style.DART_OUTPUT).read_text(encoding="utf-8")
        assert "--art-kind-agent: #123456;" in (sandbox.repo / house_style.CSS_OUTPUT).read_text(encoding="utf-8")

    @pytest.mark.parametrize(
        ("document", "missing"),
        [
            (house_style_docs.STYLE_GUIDE, "250 ms for panels"),
            (house_style_docs.SPECIMEN, "a 30 percent accent tint"),
        ],
    )
    def test_a_documented_value_that_differs_from_the_source_is_reported(self, sandbox, document, missing):
        def change_values(source):
            source["motion"]["tokens"]["panel"]["value"] = 250
            source["opacity"]["tokens"]["interactiveTint"]["value"] = 0.3

        path = sandbox.repo / document
        path.write_text(path.read_text(encoding="utf-8") + "\nThe line is #ABCDEF.\n", encoding="utf-8")
        sandbox.edit_source(change_values)
        house_style.generate(sandbox.repo)
        problems = [problem for problem in house_style.check(sandbox.repo) if document in problem]
        assert [problem for problem in problems if missing in problem]
        assert [problem for problem in problems if "#ABCDEF is not a colour" in problem]

    def test_an_edited_table_value_is_stale(self, sandbox):
        path = sandbox.repo / house_style_docs.STYLE_GUIDE
        path.write_text(path.read_text(encoding="utf-8").replace("`#2EC4B6`", "`#2EC4B7`"), encoding="utf-8")
        assert [problem for problem in house_style.check(sandbox.repo) if "stale" in problem]

    @pytest.mark.parametrize("value", ["#dbcb9f", "red", None])
    def test_a_malformed_colour_is_refused(self, value):
        source = load()
        source["color"]["ramp"]["tokens"]["accent"]["light"] = value
        with pytest.raises(SourceError, match="color.ramp.accent"):
            parse(json.dumps(source))


class TestPackage:
    def test_the_artifact_holds_the_source_css_and_dart_package_with_checksums(self, tmp_path):
        first, second = tmp_path / "first", tmp_path / "second"
        house_style.package(REPO_ROOT, first)
        house_style.package(REPO_ROOT, second)
        archive = f"artalized_house_style-{TAG[1:]}.tar.gz"
        names = {path.name for path in first.iterdir()}
        assert names == {
            "tokens.json", "artalized-house-style.css", archive, "README.md", "CHANGELOG.md", "LICENSE", "SHA256SUMS",
        }  # fmt: skip
        assert all((first / name).read_bytes() == (second / name).read_bytes() for name in names)
        for line in (first / "SHA256SUMS").read_text(encoding="utf-8").splitlines():
            digest, name = line.split("  ")
            assert hashlib.sha256((first / name).read_bytes()).hexdigest() == digest
        with tarfile.open(first / archive) as tar:
            packed = tar.extractfile(f"{archive[:-7]}/lib/artalized_house_style.dart").read()
        assert packed == (REPO_ROOT / house_style.DART_OUTPUT).read_bytes()

    def test_only_a_changed_value_counts_as_a_token_change(self):
        source = load()
        source["color"]["ramp"]["tokens"]["accent"]["description"] = "Other words."
        source["space"]["tokens"]["xs"]["value"] = 5
        del source["color"]["kind"]["tokens"]["merge"]
        assert changed_tokens(load(), source) == ["color.kind.merge", "space.xs"]


class TestRelease:
    def test_a_dry_run_stages_the_version_with_no_network_call_and_no_tag(self, sandbox):
        result = sandbox.release("--dry-run", TAG)
        assert result.returncode == 0, result.stderr
        assert (sandbox.repo / "dist/house-style" / TAG / "stage/SHA256SUMS").is_file()
        assert f"/srv/downloads/house-style/{TAG}/" in result.stdout
        assert f"https://artalized.com/downloads/house-style/{TAG}/" in result.stdout
        assert sandbox.called() == []
        assert sandbox.git("tag") == ""

    def test_a_release_uploads_then_verifies_then_tags(self, sandbox):
        result = sandbox.release(TAG)
        assert result.returncode == 0, result.stderr
        assert [call.split()[0] for call in sandbox.called()] == ["check.sh", "ssh", "rsync", "ssh"] + ["curl"] * 7
        assert sandbox.git("tag").split() == [f"house-style-{TAG}"]
        assert "already exists" in sandbox.release(TAG).stderr

    def test_a_version_already_on_the_host_is_not_overwritten(self, sandbox):
        result = sandbox.release(TAG, SSH_FAILS="1")
        assert result.returncode != 0
        assert "already published" in result.stderr
        assert not [call for call in sandbox.called() if call.startswith("rsync")]
        assert sandbox.git("tag") == ""

    def test_a_changed_token_needs_a_higher_version_and_a_changelog_entry(self, sandbox):
        sandbox.git("tag", "house-style-v0.0.9")

        def recolor(source):
            source["color"]["kind"]["tokens"]["agent"]["dark"] = "#123456"

        sandbox.edit_source(recolor)
        house_style.generate(sandbox.repo)
        refused = sandbox.release("--dry-run", TAG)
        assert refused.returncode != 0
        assert "is not above the last released" in refused.stderr
        assert "no entry naming `color.kind.agent`" in refused.stderr

        sandbox.edit_source(lambda source: source.update(version="9.0.0"))
        changelog = sandbox.repo / house_style.CHANGELOG
        with changelog.open("a", encoding="utf-8") as file:
            file.write("\n## 9.0.0\n\n- `color.kind.agent`: a new hue.\n")
        house_style.generate(sandbox.repo)
        assert sandbox.release("--dry-run", "v9.0.0").returncode == 0
