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

import '../auth/auth_controller.dart';
import '../copy/copy_format.dart';
import '../models/account_request.dart';
import '../models/server_account.dart';
import '../people/account_requests_controller.dart';
import '../people/people_api_service.dart';
import '../people/people_controller.dart';
import '../theme/app_tokens.dart';
import '../tooltips/app_tooltips.dart';
import '../widgets/error_notice.dart';
import '../widgets/relative_time.dart';
import '../widgets/skeleton.dart';

/// Who may sign in to this server and who is connected now, for its owner.
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  static const addKey = Key('people-add');
  static const refreshKey = Key('people-refresh');
  static const emailFieldKey = Key('people-email-field');
  static const confirmKey = Key('people-confirm');
  static const dialogErrorKey = Key('people-dialog-error');
  static const remoteAccessOffKey = Key('people-remote-access-off');
  static const signOutKey = Key('people-sign-out');
  static const removeKey = Key('people-remove');
  static const allowKey = Key('people-allow');
  static const allowRequestKey = Key('people-request-allow');
  static const ignoreRequestKey = Key('people-request-ignore');
  static Key requestKey(String email) => Key('people-request-$email');
  static Key rowKey(String? email) => Key('people-row-${email ?? 'local'}');
  static Key menuKey(String email) => Key('people-menu-$email');

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  static const double _maxWidth = 760;

  late final PeopleController _controller;
  late final AuthController _auth;
  late final AccountRequestsController? _requests;
  late bool _wasSignedIn;
  bool _isDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = PeopleController(context.read<PeopleApiServiceFactory>()());
    _auth = context.read<AuthController>();
    _wasSignedIn = _auth.isAuthenticated;
    _auth.addListener(_leaveWhenSignedOut);
    _requests = context.read<AccountRequestsController?>()
      ?..isReviewing = true
      ..addListener(_controller.refresh);
  }

  @override
  void dispose() {
    _auth.removeListener(_leaveWhenSignedOut);
    _requests
      ?..isReviewing = false
      ..removeListener(_controller.refresh);
    _controller.dispose();
    super.dispose();
  }

  /// This page lies on top of the first one, which shows the sign-in screen
  /// once the owner is signed out. A dialog closes itself first.
  void _leaveWhenSignedOut() {
    if (_auth.isAuthenticated) {
      _wasSignedIn = true;
    } else if (_wasSignedIn && !_isDialogOpen && mounted) {
      _wasSignedIn = false;
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _confirm(_PersonDialog dialog) async {
    _isDialogOpen = true;
    final done = await showDialog<String>(
      context: context,
      builder: (_) => dialog,
    );
    _isDialogOpen = false;
    _leaveWhenSignedOut();
    if (done != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    }
  }

  Future<void> _add() => _confirm(
    _PersonDialog(
      title: 'Add a person',
      explanation:
          'They can sign in with this Google account from now on. They see '
          'every project that has no list of its own.',
      confirmLabel: 'Add',
      onConfirm: _controller.add,
      doneMessage: (email) => '$email can sign in now',
    ),
  );

  Future<void> _signOut(ServerAccount account) => _confirm(
    _PersonDialog(
      title: 'Sign out everywhere',
      email: account.email,
      explanation: account.access == AccountAccess.owner
          ? 'This ends all your sign-ins with Google, on this device too if '
                'you signed in with Google here. You can sign in again.'
          : 'This ends every sign-in and connection of ${account.email}. They '
                'can sign in again.',
      confirmLabel: 'Sign out',
      onConfirm: _controller.signOut,
      doneMessage: (email) => '$email is signed out',
    ),
  );

  Future<void> _remove(ServerAccount account) => _confirm(
    _PersonDialog(
      title: 'Remove person',
      email: account.email,
      explanation:
          '${account.email} is disconnected right away and cannot sign in '
          'again until you allow it.',
      confirmLabel: 'Remove',
      isDestructive: true,
      onConfirm: _controller.remove,
      doneMessage: (email) => '$email is removed',
    ),
  );

  Future<void> _allow(String email) => _confirm(
    _PersonDialog(
      title: 'Allow this person?',
      email: email,
      explanation:
          '$email can sign in with this Google account from now on. They see '
          'every project that has no list of its own.',
      confirmLabel: 'Allow',
      onConfirm: _controller.add,
      doneMessage: (email) => '$email can sign in now',
    ),
  );

  Future<void> _allowAgain(String email) =>
      _changeNow(_controller.add(email), '$email can sign in again');

  Future<void> _ignore(String email) => _changeNow(
    _controller.ignoreRequest(email),
    '$email is off the list and still cannot sign in',
  );

  Future<void> _changeNow(Future<void> change, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    String outcome;
    try {
      await change;
      outcome = done;
    } on PeopleApiException catch (exception) {
      outcome = exception.message;
    }
    if (mounted) messenger.showSnackBar(SnackBar(content: Text(outcome)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('People'),
      actions: [
        IconButton(
          key: PeopleScreen.refreshKey,
          tooltip: AppTooltips.people.refresh,
          onPressed: _controller.refresh,
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: AppSpacing.sm),
      ],
    ),
    body: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: _buildBody(context),
        ),
      ),
    ),
  );

  Widget _buildBody(BuildContext context) {
    final people = _controller.people;
    final error = _controller.error;
    if (people == null) {
      return error == null
          ? const SkeletonList()
          : ErrorNotice(message: error, onRetry: _controller.refresh);
    }
    final muted = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.tokens.colors.textMuted);
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        if (error != null)
          ErrorNotice(
            message: error,
            onRetry: _controller.refresh,
            compact: true,
          ),
        Text(
          'Only you and the people you add can sign in to this server. '
          'Everybody else is refused.',
          style: muted,
        ),
        if (!people.remoteAccess) ...[
          const SizedBox(height: AppSpacing.md),
          Row(
            key: PeopleScreen.remoteAccessOffKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 18,
                color: context.tokens.colors.textMuted,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Remote access is off. The people you add can connect once '
                  'you start the server with remote access.',
                  style: muted,
                ),
              ),
            ],
          ),
        ],
        if (people.requests.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Wants to sign in',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final request in people.requests)
            _RequestRow(
              key: PeopleScreen.requestKey(request.email),
              request: request,
              onAllow: () => _allow(request.email),
              onIgnore: () => _ignore(request.email),
            ),
        ],
        const SizedBox(height: AppSpacing.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            key: PeopleScreen.addKey,
            onPressed: _add,
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Add a person'),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final account in people.accounts) ...[
          const Divider(height: 1),
          _PersonRow(
            key: PeopleScreen.rowKey(account.email),
            account: account,
            onSignOut: () => _signOut(account),
            onRemove: () => _remove(account),
            onAllow: () => _allowAgain(account.email!),
          ),
        ],
      ],
    );
  }
}

class _RequestRow extends StatelessWidget {
  const _RequestRow({
    super.key,
    required this.request,
    required this.onAllow,
    required this.onIgnore,
  });

  final AccountRequest request;
  final VoidCallback onAllow;
  final VoidCallback onIgnore;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      // The buttons move below the address where both do not fit.
      child: OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowSpacing: AppSpacing.xs,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(request.email),
              DefaultTextStyle.merge(
                style: TextStyle(color: colors.textMuted),
                child: Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    Text('${countLabel(request.attempts, 'attempt')}, last'),
                    RelativeTimestamp(request.lastRequestedAt),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              Tooltip(
                message: AppTooltips.people.ignore(request.email),
                child: TextButton(
                  key: PeopleScreen.ignoreRequestKey,
                  onPressed: onIgnore,
                  child: const Text('Ignore'),
                ),
              ),
              FilledButton.tonal(
                key: PeopleScreen.allowRequestKey,
                onPressed: onAllow,
                child: const Text('Allow'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    super.key,
    required this.account,
    required this.onSignOut,
    required this.onRemove,
    required this.onAllow,
  });

  final ServerAccount account;
  final VoidCallback onSignOut;
  final VoidCallback onRemove;
  final VoidCallback onAllow;

  String get _name =>
      account.email ??
      (account.access == AccountAccess.owner
          ? 'You'
          : "Programs on the server's computer");

  String? get _accessLabel => switch (account.access) {
    AccountAccess.owner => 'Owner',
    AccountAccess.allowed => null,
    AccountAccess.local =>
      account.email == null ? null : "On the server's computer only",
    AccountAccess.removed => 'Removed',
  };

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final isRemoved = account.access == AccountAccess.removed;
    final accessLabel = _accessLabel;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        account.email == null && account.access == AccountAccess.local
            ? Icons.computer
            : isRemoved
            ? Icons.person_off_outlined
            : Icons.person,
        color: isRemoved ? colors.textFaint : colors.textMuted,
      ),
      title: Text(
        _name,
        style: TextStyle(color: isRemoved ? colors.textMuted : colors.text),
      ),
      subtitle: DefaultTextStyle.merge(
        style: TextStyle(color: colors.textMuted),
        child: Wrap(
          spacing: AppSpacing.md,
          children: [
            if (accessLabel != null) Text(accessLabel),
            if (account.isConnected)
              ..._connected(context)
            else if (!isRemoved)
              _lastSignIn(),
          ],
        ),
      ),
      trailing: _buildAction(),
    );
  }

  List<Widget> _connected(BuildContext context) {
    final color = context.tokens.status.succeededText;
    final remote = account.remoteConnections;
    final count = countLabel(account.connections, 'connection');
    final place = remote == 0
        ? "on the server's computer"
        : remote == account.connections
        ? 'remote'
        : '$remote remote';
    return [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: AppSpacing.sm,
            height: AppSpacing.sm,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text('Connected now', style: TextStyle(color: color)),
          ),
        ],
      ),
      Text('$count, $place'),
    ];
  }

  Widget _lastSignIn() {
    final lastSignedInAt = account.lastSignedInAt;
    return lastSignedInAt == null
        ? const Text('Not signed in')
        : Wrap(
            spacing: AppSpacing.xs,
            children: [
              const Text('Last sign-in'),
              RelativeTimestamp(lastSignedInAt),
            ],
          );
  }

  Widget? _buildAction() {
    final email = account.email;
    if (email == null) {
      return null;
    }
    if (account.access == AccountAccess.removed) {
      return TextButton(
        key: PeopleScreen.allowKey,
        onPressed: onAllow,
        child: const Text('Allow again'),
      );
    }
    final isSignedIn = account.signIns > 0 || account.isConnected;
    final isOwner = account.access == AccountAccess.owner;
    if (isOwner && !isSignedIn) {
      return null;
    }
    return PopupMenuButton<VoidCallback>(
      key: PeopleScreen.menuKey(email),
      tooltip: AppTooltips.people.actions(email),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        if (isSignedIn)
          PopupMenuItem(
            key: PeopleScreen.signOutKey,
            value: onSignOut,
            child: const Text('Sign out everywhere'),
          ),
        if (!isOwner)
          PopupMenuItem(
            key: PeopleScreen.removeKey,
            value: onRemove,
            child: const Text('Remove'),
          ),
      ],
    );
  }
}

/// Asks for a person, or to confirm a change about [email], and stays open
/// with the reason when the server refuses. Resolves to the message to show.
class _PersonDialog extends StatefulWidget {
  const _PersonDialog({
    required this.title,
    required this.explanation,
    required this.confirmLabel,
    required this.onConfirm,
    required this.doneMessage,
    this.email,
    this.isDestructive = false,
  });

  final String title;
  final String explanation;
  final String confirmLabel;
  final Future<void> Function(String email) onConfirm;
  final String Function(String email) doneMessage;

  /// Null to ask for the address.
  final String? email;
  final bool isDestructive;

  @override
  State<_PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends State<_PersonDialog> {
  final TextEditingController _email = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  bool _isSubmitting = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = widget.email ?? _email.text.trim();
    if (_isSubmitting) {
      return;
    }
    if (!email.contains('@')) {
      setState(() => _error = 'Enter the email address of a Google account.');
      _emailFocus.requestFocus();
      return;
    }
    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await widget.onConfirm(email);
      if (mounted) Navigator.of(context).pop(widget.doneMessage(email));
    } on PeopleApiException catch (exception) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _error = exception.message;
      });
      if (widget.email == null) _emailFocus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final error = _error;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.email == null) ...[
              TextField(
                key: PeopleScreen.emailFieldKey,
                controller: _email,
                focusNode: _emailFocus,
                autofocus: true,
                autocorrect: false,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Email address',
                  hintText: 'name@example.com',
                ),
              ),
              const SizedBox(height: AppSpacing.md),
            ],
            Text(widget.explanation),
            if (error != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                error,
                key: PeopleScreen.dialogErrorKey,
                style: TextStyle(color: scheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: PeopleScreen.confirmKey,
          style: widget.isDestructive
              ? FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                )
              : null,
          onPressed: _isSubmitting ? null : _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
