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

import '../endpoints/run_action_gate.dart';
import '../models/pack.dart';
import '../run_fix/run_fix_api_service.dart';
import '../run_fix/run_fix_scope.dart';
import '../theme/app_tokens.dart';
import 'packs_api_service.dart';

/// "Allow Claude login" for a run that failed because its AI steps had none, or
/// nothing for any other run. Only the owner of the server can allow it, so
/// nobody else is offered it. The home project is never modifiable, also not by
/// the owner, so there it says nothing.
class ClaudeLoginButton extends StatelessWidget {
  const ClaudeLoginButton({super.key});

  static const buttonKey = Key('monitor-allow-claude-login');

  @override
  Widget build(BuildContext context) {
    final scope = RunFixScope.maybeOf(context);
    final packs = Provider.of<PacksApiServiceFactory?>(context);
    final run = scope?.controller.selectedRun;
    final missing = scope != null && scope.controller.hasFailedRun
        ? MissingClaudeLogin.tryParse(run?.failureReason)
        : null;
    if (scope == null ||
        packs == null ||
        run == null ||
        missing == null ||
        (scope.project.canModify == false && !scope.project.home)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: withRunActionGate(
          context,
          FilledButton.icon(
            key: buttonKey,
            onPressed: runActionsAllowed(context)
                ? () => _open(context, scope, packs(), missing, run.id)
                : null,
            icon: const Icon(Icons.key_outlined, size: AppIconSize.row),
            label: const Text('Allow Claude login'),
          ),
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    RunFixScope scope,
    PacksApiService service,
    MissingClaudeLogin missing,
    String runId,
  ) async {
    final continuationId = await showDialog<String>(
      context: context,
      builder: (_) => ClaudeLoginDialog(
        missing: missing,
        service: service,
        continueRun: () => scope.sessions.continueRun(
          projectId: scope.project.id,
          runId: runId,
        ),
      ),
    );
    if (continuationId != null) {
      scope.onOpenRun(scope.pipeline, continuationId);
    }
  }
}

/// Says what allowing the login gives away, allows it, and continues the run.
/// Pops with the continuation's run id, or null when none was started.
class ClaudeLoginDialog extends StatefulWidget {
  const ClaudeLoginDialog({
    super.key,
    required this.missing,
    required this.service,
    required this.continueRun,
  });

  final MissingClaudeLogin missing;
  final PacksApiService service;
  final Future<String> Function() continueRun;

  static const allowKey = Key('claude-login-allow');
  static const allowAndContinueKey = Key('claude-login-allow-and-continue');
  static const errorKey = Key('claude-login-error');

  @override
  State<ClaudeLoginDialog> createState() => _ClaudeLoginDialogState();
}

class _ClaudeLoginDialogState extends State<ClaudeLoginDialog> {
  bool _busy = false;
  bool _allowed = false;
  String? _error;

  Future<void> _allow({required bool thenContinue}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? continuationId;
    String? error;
    try {
      if (!_allowed) {
        await widget.service.allowClaudeLogin(widget.missing.pack);
        _allowed = true;
      }
      if (thenContinue) continuationId = await widget.continueRun();
    } on PackApiException catch (failure) {
      error = failure.message;
    } on RunFixApiException catch (failure) {
      error =
          'The login is allowed, but the run did not continue: '
          '${failure.message}';
    } catch (failure) {
      error = '$failure';
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(continuationId);
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.missing.pack;
    final error = _error;
    return AlertDialog(
      title: const Text('Allow Claude login'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            Text(
              pack == null
                  ? 'This pipeline belongs to no pack, so this covers every '
                        'pack and every pipeline on this server: their AI steps '
                        "may use the Claude login of the server's computer, now "
                        'and in later runs. To take it back, run: artalized '
                        'pack revoke --capability oauth_session'
                  : 'The AI steps of the pack "$pack" may then use the Claude '
                        "login of the server's computer, now and in later "
                        'runs. You can take it back on the Packs page.',
            ),
            if (widget.missing.switchedOff)
              const Text(
                'A setting on the server can also withhold the login from every '
                'pack. The failure reason of this run says how to change it.',
              ),
            const Text(
              'Continuing the run reuses the steps that completed and accepts '
              'the workspace as it is now.',
            ),
            if (error != null)
              SelectableText(
                error,
                key: ClaudeLoginDialog.errorKey,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(_allowed ? 'Close' : 'Cancel'),
        ),
        if (!_allowed)
          TextButton(
            key: ClaudeLoginDialog.allowKey,
            onPressed: _busy ? null : () => _allow(thenContinue: false),
            child: const Text('Allow only'),
          ),
        FilledButton(
          key: ClaudeLoginDialog.allowAndContinueKey,
          onPressed: _busy ? null : () => _allow(thenContinue: true),
          child: Text(_allowed ? 'Continue run' : 'Allow and continue run'),
        ),
      ],
    );
  }
}
