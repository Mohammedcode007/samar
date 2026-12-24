import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/settings.dart';
import '../core/theme.dart';
import '../core/vault.dart';
import '../shared/widgets.dart';
import 'chat_state.dart';

/// A password for the backup: hidden while typed, asked twice when it is new.
Future<String?> askBackupPassword(
  BuildContext context, {
  required bool isNew,
}) => showDialog<String>(
  context: context,
  builder: (_) => _PasswordDialog(isNew: isNew),
);

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.isNew});
  final bool isNew;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _a = TextEditingController(), _b = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _done() {
    final s = context.s;
    if (widget.isNew && _a.text.length < 8) {
      setState(() => _error = s('backupPasswordShort'));
      return;
    }
    if (widget.isNew && _a.text != _b.text) {
      setState(() => _error = s('backupPasswordMismatch'));
      return;
    }
    if (_a.text.isEmpty) return;
    Navigator.pop(context, _a.text);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      title: Text(s(widget.isNew ? 'backupPasswordNew' : 'backupPassword')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.isNew) Text(s('backupPasswordWarn')),
          const SizedBox(height: 8),
          TextField(
            controller: _a,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(hintText: s('backupPassword')),
          ),
          if (widget.isNew)
            TextField(
              controller: _b,
              obscureText: true,
              decoration: InputDecoration(hintText: s('backupPasswordAgain')),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s('cancel')),
        ),
        FilledButton(onPressed: _done, child: Text(s('done'))),
      ],
    );
  }
}

/// Brings a backup back. Returns true when it worked.
Future<bool> restoreBackup(BuildContext context, WidgetRef ref) async {
  final pw = await askBackupPassword(context, isNew: false);
  if (pw == null || !context.mounted) return false;
  try {
    final n = await ref.read(vaultProvider).restore(pw);
    ref.invalidate(chatsProvider);
    if (context.mounted) {
      toast(context, context.s('backupRestored', {'n': '$n'}));
    }
    return true;
  } on WrongPassword {
    if (context.mounted) toast(context, context.s('backupWrongPassword'));
  } catch (e) {
    if (context.mounted) toast(context, errorText(context, e));
  }
  return false;
}

/// Encrypted private chats and their backup.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});
  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  BackupInfo? _server;
  bool _loaded = false, _password = false;
  Vault get _vault => ref.read(vaultProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final server = await _vault.serverBackup();
      final has = await _vault.hasPassword;
      if (mounted) {
        setState(() {
          _server = server;
          _password = has;
          _loaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _backup({bool newPassword = false}) async {
    String? pw;
    if (!_password || newPassword) {
      pw = await askBackupPassword(context, isNew: true);
      if (pw == null || !mounted) return;
    }
    await attempt(
      context,
      () => _vault.backupNow(password: pw),
      done: context.s('backupDone'),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final server = _server;
    final mb = server == null
        ? ''
        : (server.bytes / (1024 * 1024)).toStringAsFixed(1);
    return Scaffold(
      appBar: AppBar(title: Text(s('e2eTitle'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline),
                const SizedBox(width: 12),
                Expanded(child: Text(s('e2eAbout'))),
              ],
            ),
          ),
          Section(s('backup')),
          if (!_loaded)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            ListTile(
              leading: const Icon(Icons.cloud_done_outlined),
              title: Text(
                server == null
                    ? s('backupNone')
                    : s('backupLast', {
                        'when': context.when(server.at.toLocal()),
                        'mb': mb,
                      }),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.schedule),
              title: Text(s('backupDaily')),
              subtitle: Text(s('backupDailyBody')),
              value: _vault.autoOn && _password,
              onChanged: (on) async {
                if (on && !_password) return _backup();
                await _vault.setAuto(on);
                setState(() {});
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: BusyButton(label: s('backupNow'), onPressed: _backup),
            ),
            if (_password)
              ListTile(
                leading: const Icon(Icons.password),
                title: Text(s('backupChangePassword')),
                onTap: () => _backup(newPassword: true),
              ),
            if (server != null)
              ListTile(
                leading: const Icon(Icons.restore),
                title: Text(s('backupRestore')),
                subtitle: Text(s('backupRestoreBody')),
                onTap: () async {
                  if (await restoreBackup(context, ref)) await _load();
                },
              ),
            if (server != null)
              ListTile(
                textColor: Theme.of(context).colorScheme.error,
                iconColor: Theme.of(context).colorScheme.error,
                leading: const Icon(Icons.delete_outline),
                title: Text(s('backupDelete')),
                onTap: () async {
                  if (!await confirm(
                    context,
                    s('backupDelete'),
                    s('backupDeleteBody'),
                  )) {
                    return;
                  }
                  if (!context.mounted) return;
                  await attempt(context, _vault.deleteBackup);
                  await _load();
                },
              ),
          ],
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(s('backupForgetWarn'), style: context.text.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// On a new phone: a card above the chats that offers the backup once.
class RestoreCard extends ConsumerStatefulWidget {
  const RestoreCard({super.key});
  @override
  ConsumerState<RestoreCard> createState() => _RestoreCardState();
}

class _RestoreCardState extends ConsumerState<RestoreCard> {
  BackupInfo? _offer;

  @override
  void initState() {
    super.initState();
    ref.read(vaultProvider).offerRestore().then((b) {
      if (mounted) setState(() => _offer = b);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    if (offer == null) return const SizedBox.shrink();
    final s = context.s;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s('backupFound'), style: context.text.titleSmall),
            const SizedBox(height: 4),
            Text(
              s('backupFoundBody', {'when': context.when(offer.at.toLocal())}),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () async {
                    if (await restoreBackup(context, ref) && mounted) {
                      setState(() => _offer = null);
                    }
                  },
                  child: Text(s('backupRestore')),
                ),
                TextButton(
                  onPressed: () async {
                    await ref.read(vaultProvider).declineRestore();
                    if (mounted) setState(() => _offer = null);
                  },
                  child: Text(s('notNow')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
