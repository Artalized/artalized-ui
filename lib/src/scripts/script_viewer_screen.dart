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

import '../theme/app_tokens.dart';
import 'script_api_service.dart';
import 'script_syntax_highlighter.dart';

/// Full-screen, read-only viewer for the script of one script node, or the
/// prompt file of one agent node (REQ-UI-118). It offers no edit or save action:
/// the content is selectable text, never a text field.
class ScriptViewerScreen extends StatefulWidget {
  const ScriptViewerScreen({
    super.key,
    required this.workspace,
    required this.scriptRef,
    this.isPromptFile = false,
  });

  final String workspace;
  final String scriptRef;

  /// Whether the file is an agent node's `prompt_file:`, which only changes
  /// what the read-only banner calls it.
  final bool isPromptFile;

  static const contentKey = Key('scriptViewerContent');
  static const pathLabelKey = Key('scriptViewerPathLabel');
  static const readOnlyBannerKey = Key('scriptViewerReadOnlyBanner');
  static const errorKey = Key('scriptViewerError');
  static const retryKey = Key('scriptViewerRetry');

  static Future<void> open(
    BuildContext context, {
    required String workspace,
    required String scriptRef,
    bool isPromptFile = false,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ScriptViewerScreen(
          workspace: workspace,
          scriptRef: scriptRef,
          isPromptFile: isPromptFile,
        ),
      ),
    );
  }

  @override
  State<ScriptViewerScreen> createState() => _ScriptViewerScreenState();
}

class _ScriptViewerScreenState extends State<ScriptViewerScreen> {
  Future<ScriptDocument>? _document;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _document ??= _load();
  }

  Future<ScriptDocument>? _load() {
    final service = maybeScriptApiService(context);
    return service?.readScript(widget.workspace, widget.scriptRef);
  }

  void _retry() => setState(() => _document = _load());

  @override
  Widget build(BuildContext context) {
    final document = _document;
    return Scaffold(
      appBar: AppBar(title: Text(widget.scriptRef)),
      body: document == null
          ? const Center(child: Text('Script viewing is not available'))
          : FutureBuilder<ScriptDocument>(
              future: document,
              builder: (context, snapshot) {
                if (snapshot.hasError) return _buildError(snapshot.error!);
                final loaded = snapshot.data;
                if (loaded == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return _buildLoaded(context, loaded);
              },
            ),
    );
  }

  Widget _buildError(Object error) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(error.toString(), key: ScriptViewerScreen.errorKey),
          const SizedBox(height: AppSpacing.md),
          FilledButton(
            key: ScriptViewerScreen.retryKey,
            onPressed: _retry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildLoaded(BuildContext context, ScriptDocument document) {
    final scheme = Theme.of(context).colorScheme;
    final pack = document.pack;
    final noun = widget.isPromptFile ? 'prompt file' : 'script';
    final bannerText = pack == null
        ? 'Read-only. A $noun is viewed here, never edited.'
        : "Read-only. This $noun belongs to pack '$pack' and is viewed "
              'here, never edited.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          child: Text(
            document.path,
            key: ScriptViewerScreen.pathLabelKey,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Container(
          key: ScriptViewerScreen.readOnlyBannerKey,
          color: scheme.secondaryContainer,
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Text(
            bannerText,
            style: TextStyle(color: scheme.onSecondaryContainer),
          ),
        ),
        Expanded(child: _buildContent(context, document)),
      ],
    );
  }

  Widget _buildContent(BuildContext context, ScriptDocument document) {
    final language = scriptLanguageForPath(document.path);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText.rich(
          key: ScriptViewerScreen.contentKey,
          buildScriptTextSpan(
            context,
            document.content,
            language,
            style: AppTypeScale.code,
          ),
        ),
      ),
    );
  }
}
