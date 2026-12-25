import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/chat_lock.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../core/vault.dart';
import '../shared/widgets.dart';
import 'chat_state.dart';
import 'chats_screen.dart';

/// Locks a chat. The first time, the secret code is made first.
Future<void> lockChat(BuildContext context, WidgetRef ref, String id) async {
  final lock = ref.read(chatLockProvider.notifier);
  if (!ref.read(chatLockProvider).hasCode) {
    final made = await makeLockCode(context, ref);
    if (!made || !context.mounted) return;
  }
  await lock.lock(id);
  if (context.mounted) toast(context, context.s('chatLocked'));
}

Future<void> unlockChat(BuildContext context, WidgetRef ref, String id) async {
  await ref.read(chatLockProvider.notifier).unlock(id);
  if (context.mounted) toast(context, context.s('chatUnlocked'));
}

/// Asks for a new secret code twice. Returns true when it was saved.
Future<bool> makeLockCode(BuildContext context, WidgetRef ref) async {
  final code = await showDialog<String>(
    context: context,
    builder: (_) => const _MakeCode(),
  );
  if (code == null) return false;
  await ref.read(chatLockProvider.notifier).setCode(code);
  return true;
}

class _MakeCode extends StatefulWidget {
  const _MakeCode();
  @override
  State<_MakeCode> createState() => _MakeCodeState();
}

class _MakeCodeState extends State<_MakeCode> {
  final _a = TextEditingController(), _b = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _save() {
    final s = context.s;
    final a = _a.text.trim();
    if (a.length < 4) return setState(() => _error = s('lockCodeShort'));
    if (a != _b.text.trim())
      return setState(() => _error = s('lockCodeMismatch'));
    Navigator.pop(context, a);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      icon: const _LockBadge(size: 54),
      title: Text(s('lockCodeMake')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s('lockCodeMakeBody'),
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _a,
            autofocus: true,
            obscureText: true,
            maxLength: 16,
            decoration: InputDecoration(hintText: s('lockCode')),
          ),
          TextField(
            controller: _b,
            obscureText: true,
            maxLength: 16,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              hintText: s('lockCodeAgain'),
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s('cancel')),
        ),
        FilledButton(onPressed: _save, child: Text(s('save'))),
      ],
    );
  }
}

class _LockBadge extends StatelessWidget {
  const _LockBadge({this.size = 64});
  final double size;
  @override
  Widget build(BuildContext context) {
    final warm = context.colors.warm;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [warm.withValues(alpha: .28), warm.withValues(alpha: .08)],
        ),
        border: Border.all(color: warm.withValues(alpha: .5)),
      ),
      child: Icon(Icons.lock_rounded, color: warm, size: size * .5),
    );
  }
}

/// Where the code is typed: at the door of a locked chat, or of the locked chats page.
class LockDoor extends ConsumerStatefulWidget {
  const LockDoor({super.key, this.title});
  final String? title;
  @override
  ConsumerState<LockDoor> createState() => _LockDoorState();
}

class _LockDoorState extends ConsumerState<LockDoor> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref
        .read(chatLockProvider.notifier)
        .tryCode(_text.text.trim());
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) _error = context.s('lockCodeWrong');
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? s('lockedChats'))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const _LockBadge(size: 84),
              const SizedBox(height: 18),
              Text(
                s('lockDoor'),
                style: context.text.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _text,
                autofocus: true,
                obscureText: true,
                textAlign: TextAlign.center,
                onSubmitted: (_) => _go(),
                decoration: InputDecoration(
                  hintText: s('lockCode'),
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : _go,
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(s('open')),
                ),
              ),
              TextButton(
                onPressed: () => forgotLockCode(context, ref),
                child: Text(s('lockCodeForgot')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// No code, no way in: the locked chats are deleted from this phone (as WhatsApp does), then the code goes.
Future<void> forgotLockCode(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  if (!await confirm(context, s('lockCodeForgot'), s('lockCodeForgotBody')) ||
      !context.mounted)
    return;
  await attempt(context, () async {
    final ids = ref.read(chatLockProvider).ids.toList();
    for (final id in ids) {
      try {
        await ref.read(apiProvider).delete('/chats/$id', {'eraseMine': false});
      } catch (_) {}
      await ref.read(storeProvider).write('chat:$id', null);
      await ref.read(vaultProvider).local.clear(id);
      ref.read(chatsProvider.notifier).removeLocal(id);
    }
    await ref.read(chatLockProvider.notifier).forget();
  }, done: s('lockCodeForgotDone'));
  if (context.mounted && context.canPop()) context.pop();
}

/// The locked chats, after the code.
class LockedChatsScreen extends ConsumerStatefulWidget {
  const LockedChatsScreen({super.key});
  @override
  ConsumerState<LockedChatsScreen> createState() => _LockedChatsScreenState();
}

class _LockedChatsScreenState extends ConsumerState<LockedChatsScreen> {
  final Map<String, Conversation> _fetched = {};

  Future<void> _fetchMissing(Set<String> ids, List<Conversation> loaded) async {
    final known = {...loaded.map((c) => c.id), ..._fetched.keys};
    for (final id in ids.where((id) => !known.contains(id))) {
      try {
        final c = Conversation.fromJson(
          asJson(await ref.read(apiProvider).get('/chats/$id')),
        );
        if (mounted) setState(() => _fetched[id] = c);
      } catch (_) {}
    }
  }

  Future<void> _menu() async {
    final s = context.s;
    final pick = await choose<String>(context, [
      (value: 'lock', label: s('lockNow'), icon: Icons.lock_outline),
      (value: 'code', label: s('lockCodeChange'), icon: Icons.password),
    ]);
    if (!mounted || pick == null) return;
    if (pick == 'lock') {
      ref.read(chatLockProvider.notifier).lockNow();
      context.pop();
    } else if (await makeLockCode(context, ref) && mounted) {
      toast(context, s('lockCodeSaved'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final lock = ref.watch(chatLockProvider);
    if (!lock.open) return const LockDoor();
    final loaded =
        ref.watch(chatsProvider).valueOrNull ?? const <Conversation>[];
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _fetchMissing(lock.ids, loaded),
    );
    final list = [
      ...loaded.where((c) => lock.ids.contains(c.id)),
      ..._fetched.values.where(
        (c) => lock.ids.contains(c.id) && !loaded.any((l) => l.id == c.id),
      ),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(s('lockedChats')),
        actions: [
          IconButton(onPressed: _menu, icon: const Icon(Icons.more_vert)),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.colors.raised,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.lock_rounded, size: 18, color: context.colors.warm),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s('lockedChatsNote'),
                    style: context.text.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? EmptyState(s('lockedChatsEmpty'))
                : ListView(
                    children: [
                      for (final c in list)
                        ConversationTile(c, key: ValueKey(c.id)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The row that shows up in the search when the secret code was typed there.
class LockedChatsEntry extends ConsumerWidget {
  const LockedChatsEntry({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(chatLockProvider).ids.length;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: ListTile(
        leading: const _LockBadge(size: 42),
        title: Text(context.s('lockedChats')),
        subtitle: Text(context.s('lockedChatsCount', {'n': context.number(n)})),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push('/locked-chats'),
      ),
    );
  }
}
