import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/chat_lock.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../core/vault.dart';
import 'backup.dart';
import 'local_lists.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'chat_state.dart';
import 'growth.dart';
import 'locked_chats.dart';
import 'unseen.dart';

String typeLabel(BuildContext context, String type) =>
    context.s(type == 'image' ? 'photo' : type);

String messagePreview(BuildContext context, Message m) {
  if (m.deleted) return context.s('deletedMessage');
  if (m.type == 'system') return systemText(context, m);
  final label = switch (m.type) {
    'text' => '',
    'sticker' =>
      (m.sticker ?? '').startsWith('https')
          ? context.s('sticker')
          : m.sticker ?? '',
    'gift' => '${m.gift?['icon'] ?? ''} ${context.s('gift')}',
    'invite' => '📩 ${context.s('invite.short')}:',
    'song' => '🎵',
    'tweet' => '📝 ${context.s('sharedPost')}:',
    'poll' => '${context.s('poll')}: ${m.poll?['question'] ?? ''}',
    _ when m.raw?['e2e'] is Map && (m.raw!['e2e'] as Map)['locked'] == true =>
      context.s('sealed'),
    _ => typeLabel(context, m.type),
  };
  return [label, m.text].where((x) => x.isNotEmpty).join(' ');
}

String _span(BuildContext context, int minutes) => minutes == 0
    ? context.s('forever')
    : minutes % 1440 == 0
    ? context.s('days', {'n': context.number(minutes ~/ 1440)})
    : minutes % 60 == 0
    ? context.s('hours', {'n': context.number(minutes ~/ 60)})
    : context.s('minutes', {'n': context.number(minutes)});

/// The day and the hour of something to come.
String meetTime(BuildContext context, String iso) {
  final at = DateTime.parse(iso).toLocal();
  return '${context.day(at)} ${context.time(at)}';
}

String systemText(BuildContext context, Message m) {
  final s = context.s;
  final name = m.sender?.displayName ?? '';
  final system = m.system ?? const {};
  final key = system['key'] as String? ?? '';
  final value = system['value'];
  final who = {
    'by': '${system['byName'] ?? ''}',
    'name': '${system['targetName'] ?? ''}',
  };
  return switch (key) {
    'broadcast' => [
      asJson(value)['title'],
      asJson(value)['text'],
    ].whereType<String>().where((x) => x.isNotEmpty).join(': '),
    String k when k.startsWith('song_') && s.has('sys.$k') => s('sys.$k', {
      for (final e in asJson(value).entries) e.key: '${e.value ?? ''}',
    }),
    'joined' => s('sysJoined', {'name': name}),
    'audio_started' => s('sysAudioStart', {'name': name}),
    'audio_ended' => s('sysAudioEnd'),
    'event' => s('sysEvent', {'name': name, 'title': '${value ?? ''}'}),
    'call' => _callText(context, asJson(value), m.senderId),
    'disappearing' => s(
      value is num && value > 0 ? 'sysDisappearOn' : 'sysDisappearOff',
    ),
    'role' => s(value == 'member' ? 'sys.roleNone' : 'sys.role', {
      ...who,
      'role': s('role.$value'),
    }),
    'mute' => s('sys.mute', {...who, 'time': _span(context, value as int)}),
    'ban' => s(value == 0 ? 'sys.banForever' : 'sys.ban', {
      ...who,
      'time': _span(context, (value as int) * 60),
    }),
    'team_ban' => s('sys.team_ban', who),
    'slow_on' => s('sys.slow_on', {
      ...who,
      'time': s('seconds', {'n': context.number(value as int)}),
    }),
    'guard_mute' || 'guard_ban' || 'guard_kick' => s('sys.$key', {
      ...who,
      'why': s('why.${asJson(value)['why']}'),
      'time': _span(context, asJson(value)['minutes'] as int),
    }),
    String k when k.startsWith('clear_') => s('sys.$k', {
      ...who,
      'n': context.number(int.tryParse('$value') ?? 0),
    }),
    'reset' => s('sys.reset', who),
    'here_in' => s('sys.here_in', who),
    'here_out' => s('sys.here_out', who),
    'boosted' => s('sys.boosted', {
      ...who,
      'n': context.number(asJson(value)['hours'] as int? ?? 0),
    }),
    'game_open' => s('sys.game_open', {
      ...who,
      'game': s('game.${asJson(value)['game']}'),
    }),
    'game_won' => s(
      asJson(value)['draw'] == true ? 'sys.game_draw' : 'sys.game_won',
      {
        'names': (asJson(value)['names'] as List).join('، '),
        'game': s('game.${asJson(value)['game']}'),
      },
    ),
    'battle_start' => s('sys.battle_start', {
      'a': '${(asJson(value)['names'] as List)[0]}',
      'b': '${(asJson(value)['names'] as List)[1]}',
    }),
    'battle_end' =>
      asJson(value)['name'] == null
          ? s('sys.battle_draw')
          : s('sys.battle_end', {
              'name': '${asJson(value)['name']}',
              'a': context.number((asJson(value)['scores'] as List)[0] as int),
              'b': context.number((asJson(value)['scores'] as List)[1] as int),
            }),
    'meet' => s('sys.meet', {
      ...who,
      'title': '${asJson(value)['title']}',
      'time': meetTime(context, asJson(value)['at'] as String),
    }),
    'meet_start' => s('sys.meet_start', {'title': '${asJson(value)['title']}'}),
    // A newer server may tell something this version has no words for.
    // Newer notes carry their words' values: {title}, {byName}, {minutes}…
    String k when value is Map && s.has('sys.$k') => s('sys.$k', {
      ...who,
      for (final e in asJson(value).entries) e.key: '${e.value ?? ''}',
      'party': '${asJson(value)[s.arabic ? 'partyAr' : 'partyEn'] ?? ''}',
    }),
    _ => s.has('sys.$key') ? s('sys.$key', who) : s('sys.other'),
  };
}

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});
  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  /// The new design's chips over the list: all, unread, pinned, muted. Only a view: nothing changes.
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(chatLockProvider);
    final ember = context.colors.ember;
    bool shown(Conversation c) => switch (_filter) {
      'unread' => c.unread > 0,
      'pinned' => c.pinned,
      'muted' => c.muted,
      _ => true,
    };
    // Locked chats are never in the list, even after the code: they have their own page.
    final chats = ref
        .watch(chatsProvider)
        .whenData(
          (all) => [
            for (final c in all)
              if (!lock.locked(c.id) && (!ember || shown(c))) c,
          ],
        );
    final controller = ref.read(chatsProvider.notifier);
    final connected = ref.watch(socketProvider).connected;
    final title = ValueListenableBuilder<bool>(
      valueListenable: connected,
      builder: (context, on, _) => Text(
        context.s(on || chats.isLoading ? 'chats' : 'connecting'),
        style: ember
            ? context.text.displayLarge?.copyWith(fontSize: 32, height: 1.1)
            : null,
      ),
    );
    final head = ember
        ? Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: title),
                    GlassButton(
                      icon: Icons.search_rounded,
                      tooltip: context.s('searchMessages'),
                      onPressed: () => context.push('/search-messages'),
                    ),
                    GlassButton(
                      icon: Icons.archive_outlined,
                      tooltip: context.s('archived'),
                      onPressed: () => context.push('/archived'),
                    ),
                    GlassButton(
                      icon: Icons.edit_outlined,
                      tooltip: context.s('startChat'),
                      onPressed: () => context.push('/find'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final f in const [
                        'all',
                        'unread',
                        'pinned',
                        'muted',
                      ])
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: ChoiceChip(
                            label: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Text(context.s('filter.$f')),
                            ),
                            selected: _filter == f,
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
              ],
            ),
          )
        : null;
    final body = chats.when(
      loading: () => loader,
      error: (e, _) =>
          ErrorState(e, onRetry: () => ref.invalidate(chatsProvider)),
      data: (list) => RefreshIndicator(
        onRefresh: controller.refresh,
        child: list.isEmpty
            ? CustomScrollView(
                slivers: [
                  if (head != null) SliverToBoxAdapter(child: head),
                  const SliverToBoxAdapter(child: RestoreCard()),
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      context.s(_filter == 'all' ? 'noChats' : 'noResults'),
                      action: _filter == 'all' ? context.s('findPeople') : null,
                      onAction: _filter == 'all'
                          ? () => context.push('/find')
                          : null,
                    ),
                  ),
                ],
              )
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 96),
                itemCount: list.length + 1 + (controller.hasMore ? 1 : 0),
                itemBuilder: (context, at) {
                  if (at == 0) {
                    return Column(
                      children: [
                        head ?? const _SearchPill(),
                        const RestoreCard(),
                      ],
                    );
                  }
                  final i = at - 1;
                  if (i == list.length) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => controller.loadMore(),
                    );
                    return loader;
                  }
                  return ConversationTile(list[i], key: ValueKey(list[i].id));
                },
              ),
      ),
    );
    if (ember) {
      return Scaffold(
        body: EmberBackdrop(child: SafeArea(bottom: false, child: body)),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: title,
        actions: [
          IconButton(
            tooltip: context.s('archived'),
            icon: const Icon(Icons.archive_outlined),
            onPressed: () => context.push('/archived'),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: context.s('startChat'),
        onPressed: () => context.push('/find'),
        child: const Icon(Icons.edit_outlined),
      ),
      body: body,
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
    child: Material(
      color: context.colors.raised,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/search-messages'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.search, size: 18, color: context.colors.dim),
              const SizedBox(width: 8),
              Text(
                context.s('searchMessages'),
                style: context.text.bodyMedium?.copyWith(
                  color: context.colors.dim,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Deletes a private chat from my list. My own messages can also disappear for the other person.
Future<bool> deleteChat(
  BuildContext context,
  WidgetRef ref,
  Conversation chat,
) async {
  final s = context.s;
  final both = await choose<bool>(context, [
    (value: false, label: s('deleteChatMe'), icon: Icons.delete_outline),
    (
      value: true,
      label: s('deleteChatBoth', {'name': chat.peer.displayName}),
      icon: Icons.delete_forever_outlined,
    ),
  ], title: s('deleteChat'));
  if (both == null || !context.mounted) return false;
  if (!await confirm(
        context,
        s('deleteChat'),
        s(both ? 'deleteChatBothBody' : 'clearChatWarn'),
      ) ||
      !context.mounted) {
    return false;
  }
  return attempt(context, () async {
    await ref.read(apiProvider).delete('/chats/${chat.id}', {
      'eraseMine': both,
    });
    await ref.read(storeProvider).write('chat:${chat.id}', null);
    await ref.read(vaultProvider).local.clear(chat.id);
    ref.read(chatsProvider.notifier).removeLocal(chat.id);
  }, done: s('chatDeleted'));
}

class ConversationTile extends ConsumerWidget {
  const ConversationTile(this.chat, {super.key, this.onChanged});
  final Conversation chat;
  final VoidCallback? onChanged;

  Future<void> _menu(BuildContext context, WidgetRef ref) async {
    final s = context.s;
    final api = ref.read(apiProvider);
    final blocked = ref.read(unseenProvider).blocked.contains(chat.peer.id);
    final locked = ref.read(chatLockProvider).locked(chat.id);
    final pick = await choose<String>(context, [
      (
        value: 'pin',
        label: s(chat.pinned ? 'unpin' : 'pin'),
        icon: Icons.push_pin_outlined,
      ),
      (
        value: 'archive',
        label: s(chat.archived ? 'unarchive' : 'archive'),
        icon: Icons.archive_outlined,
      ),
      (
        value: 'mute',
        label: s(chat.muted ? 'unmute' : 'mute'),
        icon: Icons.notifications_off_outlined,
      ),
      if (!chat.peer.deleted)
        (
          value: 'block',
          label: s(blocked ? 'unblock' : 'block'),
          icon: Icons.block,
        ),
      (
        value: 'lock',
        label: s(locked ? 'unlockChat' : 'lockChat'),
        icon: locked ? Icons.lock_open_outlined : Icons.lock_outline,
      ),
      (value: 'clear', label: s('deleteChat'), icon: Icons.delete_outline),
    ]);
    if (pick == null || !context.mounted) return;
    if (pick == 'lock') {
      await (locked ? unlockChat : lockChat)(context, ref, chat.id);
      onChanged?.call();
      return;
    }
    if (pick == 'block') {
      await toggleBlock(context, ref, chat.peer.id, blocked: blocked);
      return;
    }
    if (pick == 'clear') {
      if (await deleteChat(context, ref, chat)) onChanged?.call();
      return;
    }
    final until = DateTime.now().add(const Duration(hours: 8)).toUtc();
    await attempt(context, () async {
      final res = await api.patch('/chats/${chat.id}', switch (pick) {
        'pin' => {'pinned': !chat.pinned},
        'archive' => {'archived': !chat.archived},
        _ => {'mutedUntil': chat.muted ? null : until.toIso8601String()},
      });
      ref.read(chatsProvider.notifier).put(Conversation.fromJson(asJson(res)));
      onChanged?.call();
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final last = chat.lastMessage;
    final mine = last?.senderId == ref.watch(myIdProvider);
    final unread = chat.unread > 0;
    final ember = c.ember;
    return ListTile(
      contentPadding: ember
          ? const EdgeInsets.symmetric(horizontal: 18, vertical: 7)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: Avatar.of(chat.peer, size: ember ? 54 : 46),
      title: Row(
        children: [
          Expanded(
            child: NameText.of(
              chat.peer,
              style: ember
                  ? context.text.titleMedium?.copyWith(fontSize: 15.5)
                  : null,
            ),
          ),
          StreakMark(chat.peer.id),
          if (chat.muted)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Icon(
                Icons.notifications_off_outlined,
                size: 16,
                color: c.dim,
              ),
            ),
          if (chat.pinned)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Icon(Icons.push_pin, size: 16, color: c.dim),
            ),
          const SizedBox(width: 8),
          Text(context.when(chat.lastMessageAt), style: context.text.bodySmall),
        ],
      ),
      subtitle: Row(
        children: [
          if (mine && last != null && last.type != 'system' && !last.deleted)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Ticks(last, chat),
            ),
          Expanded(
            child: Text(
              last == null ? '' : messagePreview(context, last),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium?.copyWith(
                color: unread ? c.ink : c.dim,
                fontWeight: unread ? FontWeight.w500 : null,
              ),
            ),
          ),
          if (unread)
            Container(
              margin: const EdgeInsetsDirectional.only(start: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
              decoration: BoxDecoration(
                color: chat.muted
                    ? c.raised
                    : ember
                    ? const Color(0xFFF0302B)
                    : c.accent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                context.number(chat.unread),
                style: context.text.labelSmall?.copyWith(
                  color: chat.muted
                      ? c.dim
                      : ember
                      ? Colors.white
                      : c.onAccent,
                ),
              ),
            ),
        ],
      ),
      onTap: () => context.push('/chats/${chat.id}'),
      onLongPress: () => _menu(context, ref),
    );
  }
}

/// Clock → one tick → two ticks → two lit ticks.
class Ticks extends StatelessWidget {
  const Ticks(this.message, this.chat, {super.key, this.color, this.lit});
  final Message message;
  final Conversation chat;
  final Color? color, lit;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final read = message.seq <= (chat.peerReadSeq ?? 0);
    final delivered = message.seq <= chat.peerDeliveredSeq;
    final (icon, label) = message.state == SendState.sending
        ? (Icons.schedule, 'sending')
        : read
        ? (Icons.done_all, 'read')
        : delivered
        ? (Icons.done_all, 'delivered')
        : (Icons.done, 'sent');
    return Icon(
      icon,
      size: 16,
      semanticLabel: context.s(label),
      color: read && message.state == SendState.sent
          ? lit ?? c.accentText
          : color ?? c.dim,
    );
  }
}

class ArchivedScreen extends ConsumerStatefulWidget {
  const ArchivedScreen({super.key});
  @override
  ConsumerState<ArchivedScreen> createState() => _ArchivedScreenState();
}

class _ArchivedScreenState extends ConsumerState<ArchivedScreen> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.s('archived'))),
    body: PagedList<Conversation>(
      path: '/chats',
      query: const {'view': 'archived'},
      parse: Conversation.fromJson,
      empty: context.s('noArchived'),
      builder: (context, c, remove) => ref.watch(chatLockProvider).locked(c.id)
          ? const SizedBox.shrink()
          : ConversationTile(c, key: ValueKey(c.id), onChanged: remove),
    ),
  );
}

class SearchMessagesScreen extends ConsumerStatefulWidget {
  const SearchMessagesScreen({super.key, this.conversationId});
  final String? conversationId;
  @override
  ConsumerState<SearchMessagesScreen> createState() =>
      _SearchMessagesScreenState();
}

class _SearchMessagesScreenState extends ConsumerState<SearchMessagesScreen> {
  String _q = '';
  Timer? _wait;

  /// Typing the secret code here (like WhatsApp) shows the row of locked chats.
  bool _code = false;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  void _typed(String v) {
    _wait?.cancel();
    final text = v.trim();
    if (_code) setState(() => _code = false);
    if (widget.conversationId != null || text.length < 4) return;
    if (!ref.read(chatLockProvider).hasCode) return;
    _wait = Timer(const Duration(milliseconds: 350), () async {
      final ok = await ref.read(chatLockProvider.notifier).tryCode(text);
      if (mounted && ok) setState(() => _code = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(chatLockProvider);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: context.s('searchMessages')),
          onChanged: _typed,
          onSubmitted: (v) => setState(() => _q = v.trim()),
        ),
      ),
      // Private messages are kept on the phone, encrypted ones included: they are searched there.
      body: Column(
        children: [
          if (_code) const LockedChatsEntry(),
          Expanded(
            child: _q.length < 2 || _code
                ? const SizedBox.shrink()
                : LocalSearchResults(
                    _q,
                    key: ValueKey('$_q${lock.ids.length}'),
                    conversationId: widget.conversationId,
                    skip: lock.ids,
                  ),
          ),
        ],
      ),
    );
  }
}

/// How a call went, from the side of whoever reads it.
String _callText(BuildContext context, Json v, String callerId) {
  final s = context.s;
  final seconds = v['seconds'] as int? ?? 0;
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${two(seconds ~/ 60)}:${two(seconds % 60)}';
  return switch (v['status']) {
    'ended' =>
      v['video'] == true
          ? '📹 ${s('callLineVideo', {'time': time})}'
          : '📞 ${s('callLine', {'time': time})}',
    'declined' => '📵 ${s('callDeclined')}',
    _ => '📵 ${s('callMissed')}',
  };
}
