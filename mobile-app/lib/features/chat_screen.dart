import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/chat_lock.dart';
import '../core/message_log.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'calls.dart';
import 'chat_state.dart';
import 'chats_screen.dart';
import 'composer.dart';
import 'growth.dart';
import 'locked_chats.dart';
import 'report_sheet.dart';
import 'unseen.dart';
import 'wallpaper.dart';

/// The look I chose for this chat: wallpaper and theme, falling back to my general one.
final chatLookProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => asJson(
    await ref
        .read(apiProvider)
        .get('/store/looks', query: {'conversationId': id}),
  ),
);

/// Waiting messages of one place, in the same shape as sent ones.
List<Message> waitingMessages(
  List<OutboxItem> outbox,
  MessageLog log,
  String placeId,
  String myId, {
  UserCard? me,
  String? role,
}) {
  final known = log.clientIds;
  Json? preview(String? id) {
    final m = log.messages.where((m) => m.id == id).firstOrNull;
    return m == null
        ? null
        : {
            'id': m.id,
            'type': m.type,
            'text': m.text,
            'senderId': m.senderId,
            'senderName': m.sender?.displayName,
            'deleted': m.deleted,
          };
  }

  return [
    for (final i in outbox.reversed)
      // The live event can arrive before the answer: never show a message twice.
      if (i.conversationId == placeId && !known.contains(i.clientId))
        i.toMessage(
          myId,
          preview(i.payload['replyTo'] as String?),
          me: me,
          role: role,
        ),
  ];
}

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _selected = <String>{};
  Message? _replyTo, _editing;
  bool _away = false;

  ChatController get _chat => ref.read(chatProvider(widget.id).notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _maybeRead();
  }

  void _onScroll() {
    // The list is reversed: 0 is the newest message.
    if (_scroll.position.extentAfter < 600) _chat.loadOlder();
    final away = _scroll.offset > 400;
    if (away != _away) setState(() => _away = away);
    if (!away) _maybeRead();
  }

  /// Read means: this screen is in front, the app is open, and the newest message is in view.
  void _maybeRead() {
    final open = WidgetsBinding.instance.lifecycleState;
    if (!mounted || (open != null && open != AppLifecycleState.resumed)) return;
    if (ref.read(chatLockProvider).hides(widget.id)) return;
    if (ModalRoute.of(context)?.isCurrent != true || _away) return;
    _chat.markRead();
  }

  void _toLatest() => context.still
      ? _scroll.jumpTo(0)
      : _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );

  Future<void> _actions(Message m) async {
    final s = context.s;
    if (m.state != SendState.sent) return outboxSheet(context, ref, m);
    final myId = ref.read(myIdProvider);
    final mine = m.senderId == myId;
    final open = !m.deleted;
    final pick = await messageSheet(context, m, [
      ('reply', 'reply', Icons.reply, open),
      ('copy', 'copy', Icons.copy, m.text.isNotEmpty),
      (
        'translate',
        'translate',
        Icons.translate,
        m.text.isNotEmpty && !mine && translationOn(ref),
      ),
      (
        'edit',
        'edit',
        Icons.edit_outlined,
        mine && m.type == 'text' && open && !m.forwarded,
      ),
      (
        'forward',
        'forward',
        Icons.forward,
        open &&
            !m.viewOnce &&
            !const {'gift', 'poll', 'invite'}.contains(m.type),
      ),
      ('pin', m.pinned ? 'unpin' : 'pin', Icons.push_pin_outlined, open),
      ('select', 'select', Icons.check_circle_outline, true),
      ('report', 'report', Icons.flag_outlined, !mine && open),
      ('deleteMe', 'deleteForMe', Icons.delete_outline, true),
      (
        'deleteAll',
        'deleteForAll',
        Icons.delete_forever_outlined,
        mine && open,
      ),
    ]);
    if (pick == null || !mounted) return;
    if (pick.startsWith('react:')) {
      final emoji = pick.substring(6);
      final same = m.reactions.any((r) => r.userId == myId && r.emoji == emoji);
      await attempt(context, () => _chat.react(m.id, same ? null : emoji));
      return;
    }
    switch (pick) {
      case 'reply':
        setState(() {
          _editing = null;
          _replyTo = m;
        });
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        if (mounted) toast(context, s('copied'));
      case 'translate':
        await translateMessage(context, ref, m, private: true);
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = m;
        });
      case 'forward':
        await _forward([m.id]);
      case 'pin':
        await attempt(context, () => _chat.pin(m.id, !m.pinned));
      case 'select':
        setState(() => _selected.add(m.id));
      case 'report':
        final e2e = m.raw?['e2e'];
        await showReport(
          context,
          targetType: 'message',
          targetId: m.id,
          messageKey: e2e is Map ? e2e['key'] as String? : null,
        );
      case 'deleteMe':
        await attempt(context, () => _chat.remove([m.id], everyone: false));
      case 'deleteAll':
        await attempt(context, () => _chat.remove([m.id], everyone: true));
    }
  }

  Future<void> _forward(List<String> ids) async {
    final chats = (ref.read(chatsProvider).valueOrNull ?? const [])
        .where((c) => !c.peer.deleted)
        .toList();
    final to = await choose<String>(context, [
      for (final c in chats)
        (value: c.id, label: c.peer.displayName, icon: null),
    ], title: context.s('forwardTo'));
    if (to == null || !mounted) return;
    // Encrypted messages are sent again from this phone, encrypted for the new reader.
    final log =
        ref.read(chatProvider(widget.id)).valueOrNull?.log.messages ?? const [];
    final sealed = [
      for (final m in log)
        if (ids.contains(m.id) && m.raw?['e2e'] is Map && !m.deleted) m,
    ];
    final plain = ids.where((i) => !sealed.any((m) => m.id == i)).toList();
    for (final m in sealed) {
      final path = m.media?.url;
      if (m.media != null && (path == null || !path.startsWith('/'))) continue;
      ref
          .read(outboxProvider.notifier)
          .add(
            OutboxItem(
              conversationId: to,
              createdAt: DateTime.now(),
              localPath: m.media == null ? null : path,
              payload: {
                'clientId': newClientId(),
                'type': m.type,
                'text': m.text,
                if (m.raw?['style'] != null) 'style': m.raw!['style'],
              },
            ),
          );
    }
    final ok =
        plain.isEmpty ||
        await attempt(
          context,
          () => ref.read(apiProvider).post('/chats/${widget.id}/forward', {
            'messageIds': plain,
            'to': [to],
          }),
        );
    if (ok && mounted) {
      setState(_selected.clear);
      if (to != widget.id) context.push('/chats/$to');
    }
  }

  Future<void> _menu(Conversation chat) async {
    final s = context.s;
    final blocked = ref.read(unseenProvider).blocked.contains(chat.peer.id);
    final locked = ref.read(chatLockProvider).locked(chat.id);
    final pick = await choose<String>(context, [
      (
        value: 'profile',
        label: chat.peer.displayName,
        icon: Icons.person_outline,
      ),
      (value: 'search', label: s('searchMessages'), icon: Icons.search),
      (
        value: 'media',
        label: s('sharedMedia'),
        icon: Icons.photo_library_outlined,
      ),
      (
        value: 'pinned',
        label: s('pinnedMessages'),
        icon: Icons.push_pin_outlined,
      ),
      (value: 'timer', label: s('disappearing'), icon: Icons.timer_outlined),
      (value: 'looks', label: s('chatLook'), icon: Icons.palette_outlined),
      (value: 'wall', label: s('wall.title'), icon: Icons.wallpaper_outlined),
      (
        value: 'scheduled',
        label: s('scheduledMessages'),
        icon: Icons.schedule_send,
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
      (value: 'report', label: s('report'), icon: Icons.flag_outlined),
      (value: 'delete', label: s('deleteChat'), icon: Icons.delete_outline),
    ]);
    if (!mounted) return;
    switch (pick) {
      case 'lock':
        await (locked ? unlockChat : lockChat)(context, ref, chat.id);
      case 'mute':
        await attempt(context, () async {
          final until = DateTime.now().add(const Duration(hours: 8)).toUtc();
          final res = await ref.read(apiProvider).patch('/chats/${chat.id}', {
            'mutedUntil': chat.muted ? null : until.toIso8601String(),
          });
          ref
              .read(chatsProvider.notifier)
              .put(Conversation.fromJson(asJson(res)));
          ref.invalidate(chatProvider(widget.id));
        }, done: s('done'));
      case 'block':
        await toggleBlock(context, ref, chat.peer.id, blocked: blocked);
      case 'report':
        await showReport(context, targetType: 'user', targetId: chat.peer.id);
      case 'delete':
        if (await deleteChat(context, ref, chat) && mounted) context.pop();
      case 'profile':
        context.push('/users/${chat.peer.id}');
      case 'search':
        context.push('/search-messages?in=${widget.id}');
      case 'media':
        context.push('/shared/chats/${widget.id}');
      case 'pinned':
        await showPinned(context, ref, '/chats/${widget.id}', Message.fromJson);
      case 'wall':
        await pickWallpaper(context, ref, widget.id);
      case 'looks':
        await context.push('/inventory?chat=${widget.id}');
        ref.invalidate(chatLookProvider(widget.id));
      case 'scheduled':
        context.push('/scheduled');
      case 'timer':
        final seconds = await choose<int>(
          context,
          [
            (value: 0, label: s('off'), icon: null),
            (value: 86400, label: s('day1'), icon: null),
            (value: 604800, label: s('week1'), icon: null),
            (value: 7776000, label: s('month3'), icon: null),
          ],
          title: s('disappearing'),
          selected: chat.disappearingSeconds,
        );
        if (seconds != null && mounted) {
          await attempt(context, () => _chat.setDisappearing(seconds));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    // A locked chat opens only after the code, even from a notification or a profile.
    if (ref.watch(chatLockProvider.select((l) => l.hides(widget.id)))) {
      return LockDoor(title: context.s('lockedChat'));
    }
    final async = ref.watch(chatProvider(widget.id));
    ref.listen(chatProvider(widget.id), (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRead());
    });
    final s = async.valueOrNull;
    if (s == null) {
      return Scaffold(
        appBar: AppBar(),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(chatProvider(widget.id)),
              )
            : loader,
      );
    }
    final chat = s.conversation;
    final myId = ref.watch(myIdProvider);
    final look = ref.watch(chatLookProvider(widget.id)).valueOrNull;
    final paper = look?['wallpaper'] ?? look?['chat_theme'];
    final messages = [
      ...waitingMessages(ref.watch(outboxProvider), s.log, widget.id, myId),
      ...s.log.messages,
    ];
    final quoted = _editing ?? _replyTo;
    final ember = context.colors.ember;
    return Scaffold(
      appBar: _selected.isNotEmpty ? _selectionBar() : _bar(chat, s.typing),
      floatingActionButtonLocation: FloatingActionButtonLocation.miniEndFloat,
      floatingActionButton: _away ? LatestButton(_toLatest) : null,
      body: Column(
        children: [
          Expanded(
            child: DecoratedBox(
              // My own photo or color wins, then a wallpaper from the store, then the new design's warm glow.
              decoration:
                  wallDecoration(
                    (ref.watch(wallpapersProvider))[widget.id] ??
                        ref.read(wallpapersProvider)['*'],
                  ) ??
                  BoxDecoration(
                    gradient: paper is Map
                        ? gradientOf(asJson(paper))
                        : ember
                        ? LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color.lerp(
                                context.colors.glow,
                                context.colors.canvas,
                                .45,
                              )!,
                              context.colors.canvas,
                            ],
                          )
                        : null,
                  ),
              child: messages.isEmpty
                  ? EmptyState(context.s('sayHello'))
                  : MessageList(
                      messages: messages,
                      hasOlder: s.log.hasOlder,
                      controller: _scroll,
                      myId: myId,
                      chat: chat,
                      selected: _selected,
                      onActions: _actions,
                      onToggle: _selected.isEmpty
                          ? null
                          : (m) => setState(
                              () => _selected.contains(m.id)
                                  ? _selected.remove(m.id)
                                  : _selected.add(m.id),
                            ),
                    ),
            ),
          ),
          if (ref.watch(unseenProvider).blocked.contains(chat.peer.id))
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.s('youBlocked', {'name': chat.peer.displayName}),
                      style: context.text.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => toggleBlock(
                        context,
                        ref,
                        chat.peer.id,
                        blocked: true,
                      ),
                      child: Text(context.s('unblock')),
                    ),
                  ],
                ),
              ),
            )
          else
            Composer(
              place: 'chat',
              placeId: widget.id,
              draftKey: 'draft:${widget.id}',
              onTyping: _chat.typing,
              onSent: () {
                setState(() => _replyTo = null);
                if (_scroll.hasClients) _toLatest();
              },
              onEdit: (text) => _chat.edit(_editing!.id, text),
              onCancel: () => setState(() {
                _editing = null;
                _replyTo = null;
              }),
              quoted: _replyTo,
              editing: _editing,
              quotedText: quoted == null ? '' : messagePreview(context, quoted),
              giftTo: chat.peer.deleted ? null : chat.peer.id,
              giftToName: chat.peer.displayName,
            ),
        ],
      ),
    );
  }

  PreferredSizeWidget _bar(Conversation chat, bool typing) {
    final peer = chat.peer;
    return AppBar(
      titleSpacing: 0,
      title: InkWell(
        onTap: peer.deleted ? null : () => context.push('/users/${peer.id}'),
        child: Row(
          children: [
            Avatar.of(peer, size: context.colors.ember ? 42 : 36),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: NameText.of(peer)),
                      StreakMark(peer.id),
                    ],
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: ref.read(socketProvider).connected,
                    builder: (context, on, _) {
                      final text = !on
                          ? context.s('connecting')
                          : typing
                          ? context.s('typing')
                          : peer.online == true
                          ? context.s('online')
                          : peer.lastSeenAt != null
                          ? context.s('lastSeen', {
                              'time': context.when(peer.lastSeenAt!),
                            })
                          : '';
                      return text.isEmpty
                          ? const SizedBox.shrink()
                          : Text(
                              text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelSmall?.copyWith(
                                color: on && (typing || peer.online == true)
                                    ? context.colors.ember
                                          ? context.colors.good
                                          : context.colors.accentText
                                    : context.colors.dim,
                              ),
                            );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      toolbarHeight: context.colors.ember ? 62 : null,
      backgroundColor: context.colors.ember
          ? Color.lerp(context.colors.glow, context.colors.canvas, .45)
          : null,
      actions: [
        if (!chat.peer.deleted &&
            (ref.watch(featuresProvider).valueOrNull?['video'] ?? true) == true)
          context.colors.ember
              ? GlassButton(
                  icon: Icons.videocam_outlined,
                  tooltip: context.s('callVideo'),
                  size: 40,
                  onPressed: () =>
                      startCall(context, ref, chat.peer.id, video: true),
                )
              : IconButton(
                  tooltip: context.s('callVideo'),
                  icon: const Icon(Icons.videocam_outlined),
                  onPressed: () =>
                      startCall(context, ref, chat.peer.id, video: true),
                ),
        if (!chat.peer.deleted)
          context.colors.ember
              ? GlassButton(
                  icon: Icons.call_outlined,
                  tooltip: context.s('callVoice'),
                  size: 40,
                  onPressed: () => startCall(context, ref, chat.peer.id),
                )
              : IconButton(
                  tooltip: context.s('callVoice'),
                  icon: const Icon(Icons.call_outlined),
                  onPressed: () => startCall(context, ref, chat.peer.id),
                ),
        if (chat.disappearingSeconds > 0)
          Icon(
            Icons.timer_outlined,
            size: 20,
            color: context.colors.dim,
            semanticLabel: context.s('disappearing'),
          ),
        if (context.colors.ember)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: GlassButton(
              icon: Icons.more_vert,
              tooltip: MaterialLocalizations.of(context).showMenuTooltip,
              size: 40,
              onPressed: () => _menu(chat),
            ),
          )
        else
          IconButton(
            tooltip: MaterialLocalizations.of(context).showMenuTooltip,
            onPressed: () => _menu(chat),
            icon: const Icon(Icons.more_vert),
          ),
      ],
    );
  }

  PreferredSizeWidget _selectionBar() => AppBar(
    leading: IconButton(
      tooltip: context.s('cancel'),
      icon: const Icon(Icons.close),
      onPressed: () => setState(_selected.clear),
    ),
    title: Text(context.s('selected', {'n': context.number(_selected.length)})),
    actions: [
      IconButton(
        tooltip: context.s('forward'),
        icon: const Icon(Icons.forward),
        onPressed: () => _forward(_selected.take(20).toList()),
      ),
      IconButton(
        tooltip: context.s('deleteForMe'),
        icon: const Icon(Icons.delete_outline),
        onPressed: () async {
          final ids = _selected.toList();
          final ok = await attempt(
            context,
            () => _chat.remove(ids, everyone: false),
          );
          if (ok && mounted) setState(_selected.clear);
        },
      ),
    ],
  );
}

class LatestButton extends StatelessWidget {
  const LatestButton(this.onPressed, {super.key});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 72),
    child: FloatingActionButton.small(
      tooltip: context.s('latest'),
      onPressed: onPressed,
      child: const Icon(Icons.keyboard_arrow_down),
    ),
  );
}

/// Chats answer with a list, rooms and groups with a page.
Future<void> showPinned(
  BuildContext context,
  WidgetRef ref,
  String path,
  Message Function(Json) parse,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .6,
      ),
      child: FutureBuilder<dynamic>(
        future: ref.read(apiProvider).get('$path/pinned'),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          if (!snap.hasData) return loader;
          final data = snap.data;
          final list = mapList(data is Map ? data['items'] : data, parse);
          if (list.isEmpty) return EmptyState(context.s('noPinned'));
          return ListView(
            shrinkWrap: true,
            children: [
              for (final m in list)
                ListTile(
                  title: Text(
                    messagePreview(context, m),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(context.when(m.createdAt)),
                ),
            ],
          );
        },
      ),
    ),
  ),
);
