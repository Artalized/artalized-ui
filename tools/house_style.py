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
"""Generate, check and package the Artalized house style.

house-style/tokens.json is the one source. From it this tool generates the Dart theme values
(lib/src/theme/house_style.g.dart), the CSS custom properties
(house-style/artalized-house-style.css) and the value tables of doc/house-style.md and its
specimen page.

Subcommands:
  generate               rewrite every generated file from the source
  check                  fail when a generated file is stale, or a document disagrees with the source
  package --tag vX.Y.Z --output DIR [--previous TOKENS]
                         write the versioned artifact; --previous is the source of the last
                         release, and every token changed since needs a changelog entry

Stdlib only.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import re
import sys
import tarfile
from pathlib import Path

import house_style_css
import house_style_dart
import house_style_docs
from house_style_source import REPO_ROOT, SOURCE_PATH, SourceError, changed_tokens, load, parse

DART_OUTPUT = "lib/src/theme/house_style.g.dart"
CSS_OUTPUT = "house-style/artalized-house-style.css"
CHANGELOG = "house-style/CHANGELOG.md"
_DOCUMENTS = (house_style_docs.STYLE_GUIDE, house_style_docs.SPECIMEN, house_style_docs.README)
_DART_PACKAGE = "artalized_house_style"


def outputs(root: Path, source: dict) -> dict[str, str]:
    """Every generated file and what the source says it holds."""
    generated = {DART_OUTPUT: house_style_dart.render(source), CSS_OUTPUT: house_style_css.render(source)}
    for document in _DOCUMENTS:
        text = (root / document).read_text(encoding="utf-8")
        generated[document] = house_style_docs.render(source, document, text)
    return generated


def generate(root: Path) -> list[str]:
    """Rewrites the stale files and returns their paths."""
    written = []
    for path, text in outputs(root, load(root)).items():
        if not (root / path).is_file() or (root / path).read_text(encoding="utf-8") != text:
            (root / path).write_text(text, encoding="utf-8")
            written.append(path)
    return written


def check(root: Path) -> list[str]:
    source = load(root)
    problems = []
    for path, text in outputs(root, source).items():
        current = (root / path).read_text(encoding="utf-8") if (root / path).is_file() else None
        if current != text:
            problems.append(f"{path} is stale; run `python3 tools/house_style.py generate`")
        if path in _DOCUMENTS:
            problems += house_style_docs.problems(source, path, text)
    if _changelog_section(root, source["version"]) is None:
        problems.append(f"{CHANGELOG} has no '## {source['version']}' section")
    return problems


def _changelog_section(root: Path, version: str) -> str | None:
    text = (root / CHANGELOG).read_text(encoding="utf-8")
    match = re.search(rf"^## {re.escape(version)}\n(.*?)(?=^## |\Z)", text, re.DOTALL | re.MULTILINE)
    return match[1] if match else None


def release_problems(root: Path, tag: str, previous: dict | None) -> list[str]:
    """Why the source cannot be packaged as this tag."""
    source = load(root)
    problems = check(root)
    version = source["version"]
    if tag != f"v{version}":
        problems.append(f"tag {tag} disagrees with version {version} of {SOURCE_PATH}")
    if previous is None:
        return problems
    if _order(version) <= _order(previous["version"]):
        problems.append(f"version {version} is not above the last released {previous['version']}")
    section = _changelog_section(root, version) or ""
    problems += [
        f"{CHANGELOG}: version {version} has no entry naming `{path}`, which changed since {previous['version']}"
        for path in changed_tokens(previous, source)
        if f"`{path}`" not in section
    ]
    return problems


def _order(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split("."))


def package(root: Path, output: Path) -> None:
    """Writes the files of one version, the same bytes for the same source every time."""
    version = load(root)["version"]
    shipped = {
        "tokens.json": root / SOURCE_PATH,
        "artalized-house-style.css": root / CSS_OUTPUT,
        "README.md": root / house_style_docs.README,
        "CHANGELOG.md": root / CHANGELOG,
        "LICENSE": root / "LICENSE",
    }
    contents = {name: path.read_bytes() for name, path in shipped.items()}
    contents[f"{_DART_PACKAGE}-{version}.tar.gz"] = _archive(
        f"{_DART_PACKAGE}-{version}",
        {
            "pubspec.yaml": _pubspec(version).encode(),
            f"lib/{_DART_PACKAGE}.dart": (root / DART_OUTPUT).read_bytes(),
            **{name: contents[name] for name in ("README.md", "CHANGELOG.md", "LICENSE")},
        },
    )
    sums = "".join(f"{hashlib.sha256(data).hexdigest()}  {name}\n" for name, data in sorted(contents.items()))
    output.mkdir(parents=True)
    for name, data in {**contents, "SHA256SUMS": sums.encode()}.items():
        (output / name).write_bytes(data)


def _pubspec(version: str) -> str:
    return f"""\
name: {_DART_PACKAGE}
description: The Artalized house-style tokens as Flutter constants.
version: {version}
publish_to: none

environment:
  sdk: ^3.0.0

dependencies:
  flutter:
    sdk: flutter

flutter:
  uses-material-design: true
"""


def _archive(top: str, files: dict[str, bytes]) -> bytes:
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, data in sorted(files.items()):
            entry = tarfile.TarInfo(f"{top}/{name}")
            entry.size = len(data)
            entry.mode = 0o644
            tar.addfile(entry, io.BytesIO(data))
    return gzip.compress(archive.getvalue(), mtime=0)


def _parse_arguments(arguments: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=REPO_ROOT, help="the repository to work on")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("generate")
    commands.add_parser("check")
    packaging = commands.add_parser("package")
    packaging.add_argument("--tag", required=True)
    packaging.add_argument("--output", type=Path, required=True)
    packaging.add_argument("--previous", type=Path)
    return parser.parse_args(arguments)


def _run(options: argparse.Namespace) -> list[str]:
    if options.command == "generate":
        for path in generate(options.root):
            print(f"wrote {path}")
        return []
    if options.command == "check":
        return check(options.root)
    previous = parse(options.previous.read_text(encoding="utf-8")) if options.previous else None
    problems = release_problems(options.root, options.tag, previous)
    if not problems:
        package(options.root, options.output)
    return problems


def main(arguments: list[str] | None = None) -> int:
    options = _parse_arguments(arguments)
    try:
        problems = _run(options)
    except SourceError as error:
        problems = [str(error)]
    for problem in problems:
        print(f"FAIL: {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
