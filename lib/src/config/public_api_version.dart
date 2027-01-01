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

/// The public add-on API major this client speaks.
///
/// Mirrors `PUBLIC_API_MAJOR` of the platform's `artalized_server.public_api`
/// -- the compatibility boundary a client pins on. Within one major, server
/// changes are additive only, so a client built against a given major keeps
/// working against any server serving that same major.
///
/// `platform-pin.json` at the repository root declares the same major together
/// with the published platform version the integration tests install.
/// `tools/platform_pin.py check-declaration` fails the moment this literal and
/// the pin drift; `check-installed` and `check-server` fail when the installed
/// platform package or a running server serves another major.
const int kClientPublicApiMajor = 1;
