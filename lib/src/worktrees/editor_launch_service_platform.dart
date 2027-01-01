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

// Conditional-import seam for the default production EditorLaunchService:
// the `dart:io` implementation on desktop targets, an unsupported stub on
// web. Mirrors `ui/lib/src/discovery/dev_json_discovery.dart`, the
// repository's only other conditional-import precedent.
export 'editor_launch_service_web.dart'
    if (dart.library.io) 'editor_launch_service_io.dart';
