// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

const String _restartCommand = 'artalized server restart';

/// How to upgrade a server by hand, by the way it was installed. Only for a
/// server too old to say which one applies; a newer one sends its own steps.
const Map<String, List<String>> manualUpgradeCommands = {
  'Installed with uv tool or install.sh': [
    'uv tool install --upgrade artalized',
    _restartCommand,
  ],
  'Installed with pipx': ['pipx install --force artalized', _restartCommand],
  'Checkout': [
    'Update the checkout the server runs from, for example with git pull',
    _restartCommand,
  ],
};
