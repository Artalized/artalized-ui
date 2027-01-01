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

import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'client_installer.dart';
import 'web_reloader.dart';

/// Longer than a slow line needs for the compiled client.
const Duration _refetchTimeout = Duration(minutes: 2);

/// The host decides the version of a web client, so installing is a reload.
ClientInstaller? createPlatformClientInstaller() => WebReloader(
  refetch: _refetch,
  reload: () => web.window.location.reload(),
);

/// The cache mode `reload` skips the browser cache and stores the answer in it.
Future<String> _refetch(String path) async {
  final url = Uri.parse(web.document.baseURI).resolve(path).toString();
  final response = await web.window
      .fetch(url.toJS, web.RequestInit(cache: 'reload'))
      .toDart
      .timeout(_refetchTimeout);
  final httpStatus = response.status;
  if (!response.ok) {
    throw StateError('$url answered HTTP $httpStatus');
  }
  return (await response.text().toDart.timeout(_refetchTimeout)).toDart;
}
