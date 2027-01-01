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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_version_info.dart';
import '../config/client_license.dart';
import '../theme/app_tokens.dart';

/// The version, the client's licence and a link to the page that lists every
/// open-source licence the client carries.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const versionKey = Key('about-version');
  static const licenceStatusKey = Key('about-licence-status');
  static const licencesKey = Key('about-licences');

  void _showLicences(BuildContext context) {
    showLicensePage(
      context: context,
      applicationName: 'Artalized',
      applicationVersion: context.read<AppVersionInfo>().displayLabel ?? '',
    );
  }

  @override
  Widget build(BuildContext context) {
    final versionLabel = context.read<AppVersionInfo>().displayLabel ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('About Artalized')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Artalized', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(versionLabel, key: versionKey),
            const SizedBox(height: AppSpacing.xl),
            const ListTile(
              key: licenceStatusKey,
              contentPadding: EdgeInsets.zero,
              title: Text('Licence'),
              subtitle: Text(clientLicenceName),
            ),
            const Divider(),
            ListTile(
              key: licencesKey,
              contentPadding: EdgeInsets.zero,
              title: const Text('Licences'),
              subtitle: const Text('View all open-source licences'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showLicences(context),
            ),
          ],
        ),
      ),
    );
  }
}
