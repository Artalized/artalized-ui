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
"""Tests in this directory run against the installed, published platform package.

Without it they are skipped, unless ARTALIZED_REQUIRE_PLATFORM=1 (scripts/check.sh sets it),
which turns a missing package into a failure so the check can never pass vacuously.
"""

import importlib.util
import os

if importlib.util.find_spec("artalized_server") is None:
    if os.environ.get("ARTALIZED_REQUIRE_PLATFORM") == "1":
        raise RuntimeError("ARTALIZED_REQUIRE_PLATFORM=1 but the artalized platform package is not installed")
    # Not collected at all: the modules import artalized_server at module level.
    collect_ignore_glob = ["test_*.py"]
