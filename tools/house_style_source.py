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
"""The house-style source, house-style/tokens.json: reading, validating and naming its tokens."""

from __future__ import annotations

import json
import re
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SOURCE_PATH = "house-style/tokens.json"
THEMES = ("dark", "light")

_HEX = re.compile(r"#[0-9A-F]{6}(?:[0-9A-F]{2})?")
_NAME = re.compile(r"[a-z][a-zA-Z0-9]*")
_VERSION = re.compile(r"\d+\.\d+\.\d+")
# What a token carries besides its value: words, not style.
_WORDS = ("description", "rationale", "role", "label")


class SourceError(ValueError):
    """The token source is not usable."""


def parse(text: str) -> dict:
    try:
        source = json.loads(text)
    except json.JSONDecodeError as error:
        raise SourceError(f"{SOURCE_PATH} is not valid JSON: {error}") from error
    if not _VERSION.fullmatch(source.get("version", "")):
        raise SourceError(f"{SOURCE_PATH}: version is not X.Y.Z")
    for path, token in token_leaves(source).items():
        _check_token(path, token)
    return source


def load(root: Path = REPO_ROOT) -> dict:
    return parse((root / SOURCE_PATH).read_text(encoding="utf-8"))


def _check_token(path: str, token: object) -> None:
    if not _NAME.fullmatch(path.rsplit(".", 1)[-1]):
        raise SourceError(f"{path}: a token name is camelCase")
    if not path.startswith("color."):
        return
    values = [token.get(theme) for theme in THEMES] if "value" not in token else [token["value"]]
    for value in values:
        if not isinstance(value, str) or not _HEX.fullmatch(value):
            raise SourceError(f"{path}: {value!r} is not #RRGGBB or #RRGGBBAA in upper case")


def groups(source: dict) -> dict[str, dict]:
    """Every token group by its path, such as 'color.ramp' or 'space'."""
    found = {f"color.{name}": group for name, group in source["color"].items()}
    found.update({name: group for name, group in source.items() if isinstance(group, dict) and "tokens" in group})
    return found


def token_leaves(source: dict) -> dict[str, dict]:
    """Every token by its path, such as 'color.ramp.accent'."""
    leaves = {
        f"{path}.{name}": token for path, group in groups(source).items() for name, token in group["tokens"].items()
    }
    leaves["modelHue"] = source["modelHue"]
    return leaves


def changed_tokens(previous: dict, current: dict) -> list[str]:
    """The tokens added, removed or given another value; words about a token do not count."""

    def values(source: dict) -> dict[str, dict]:
        return {
            path: {key: value for key, value in token.items() if key not in _WORDS}
            for path, token in token_leaves(source).items()
        }

    before, after = values(previous), values(current)
    return sorted(path for path in before.keys() | after.keys() if before.get(path) != after.get(path))


def number(value: float) -> str:
    """The shortest form both Dart and CSS read: 2, 10.5, 0.14."""
    return str(int(value)) if value == int(value) else repr(value)


def kebab(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "-", name).lower()
