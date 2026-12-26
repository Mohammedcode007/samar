import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/engine.dart' show boostSeconds;
import '../fx/fx.dart';
import '../fx/sounds.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'audio_stage.dart';
import 'bubble.dart';
import 'chat_screen.dart';
import 'chat_state.dart';
import 'chats_screen.dart';
import 'composer.dart';
import 'gifts.dart';
import 'report_sheet.dart';
import 'spaces_screens.dart';
import 'spaces_state.dart';
import 'local_lists.dart';
import 'together.dart';
import 'lively_room.dart';
import 'party.dart';
import 'wallpaper.dart';
import 'unseen.dart';
import '../games/game_panel.dart';

/// A public room or a private group, open on the screen.
class SpaceScreen extends ConsumerStatefulWidget {
  const SpaceScreen(this.kind, this.id, {super.key});
  final String kind, id;
  @override
  ConsumerState<SpaceScreen> createState() => _SpaceScreenState();
}

class _SpaceScreenState extends ConsumerState<SpaceScreen> {
  final _scroll = ScrollController();
  Message? _replyTo, _editing;
  bool _away = false;
  SpaceKey get _key => (kind: widget.kind, id: widget.id);
  SpaceController get _space => ref.read(spaceProvider(_key).notifier);

  @override
  void initState() {
    super.initState();
    // Real gift animations are loaded early, so an animal does not appear late or half drawn.
    ref.read(giftsProvider.future).then((all) {
      if (mounted) warmGiftArt(context, all);
    }, onError: (_) {});
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _space.loadOlder();
      final away = _scroll.offset > 400;
      if (away != _away) setState(() => _away = away);
      if (!away) _maybeRead();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _maybeRead() {
    if (mounted && !_away && ModalRoute.of(context)?.isCurrent == true) {
      _space.markRead();
    }
  }

  Future<void> _actions(Space space, Message m) async {
    final s = context.s;
    if (m.state != SendState.sent) return outboxSheet(context, ref, m);
    final mine = m.senderId == ref.read(myIdProvider);
    final open = !m.deleted;
    final pick = await messageSheet(context, m, reactions: space.joined, [
      ('reply', 'reply', Icons.reply, open && space.joined),
      ('profile', 'viewProfile', Icons.person_outline, !mine),
      (
        'mention',
        'mention',
        Icons.alternate_email,
        !mine && m.sender != null && space.joined,
      ),
      ('copy', 'copy', Icons.copy, m.text.isNotEmpty),
      (
        'translate',
        'translate',
        Icons.translate,
        // Translation lives in private chats and rooms, not in groups.
        space.kind == 'room' &&
            m.text.isNotEmpty &&
            !mine &&
            translationOn(ref),
      ),
      ('edit', 'edit', Icons.edit_outlined, mine && m.type == 'text' && open),
      (
        'pin',
        m.pinned ? 'unpin' : 'pin',
        Icons.push_pin_outlined,
        open && space.can('pin'),
      ),
      (
        'manage',
        'manageMember',
        Icons.admin_panel_settings_outlined,
        !mine &&
            m.sender != null &&
            space.rank > _rankOf(m) &&
            (space.can('mute') || space.can('ban') || space.can('assignRoles')),
      ),
      (
        'hide',
        'hideMessages',
        Icons.visibility_off_outlined,
        !mine && m.senderId.isNotEmpty,
      ),
      ('block', 'block', Icons.block, !mine && m.senderId.isNotEmpty),
      ('report', 'report', Icons.flag_outlined, !mine && open),
      (
        'delete',
        'delete',
        Icons.delete_outline,
        open && (mine || space.can('deleteMessages')),
      ),
    ]);
    if (pick == null || !mounted) return;
    if (pick.startsWith('react:')) {
      final emoji = pick.substring(6);
      await attempt(
        context,
        () => _space.react(m.id, m.myReaction == emoji ? null : emoji),
      );
      return;
    }
    switch (pick) {
      case 'reply':
        setState(() {
          _editing = null;
          _replyTo = m;
        });
      case 'profile':
        context.push('/users/${m.senderId}');
      case 'mention':
        mentionRequest.value = m.sender;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        if (mounted) toast(context, s('copied'));
      case 'translate':
        await translateMessage(context, ref, m);
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = m;
        });
      case 'pin':
        await attempt(context, () => _space.pin(m.id, !m.pinned));
      case 'hide':
        await attempt(
          context,
          () => ref.read(unseenProvider.notifier).hide(m.senderId, true),
          done: s('messagesHidden'),
        );
      case 'block':
        await toggleBlock(context, ref, m.senderId, blocked: false);
      case 'manage':
        await manageMember(
          context,
          ref,
          space,
          m.sender!,
          role: m.role ?? 'member',
          rank: _rankOf(m),
          badges: m.localBadges,
        );
      case 'report':
        await showReport(
          context,
          targetType: '${widget.kind}_message',
          targetId: m.id,
        );
      case 'delete':
        await attempt(context, () => _space.delete([m.id]));
    }
  }

  static int _rankOf(Message m) =>
      asJson(m.raw?['sender'] ?? const {})['rank'] as int? ?? 0;

  /// The back button only hides the room. Going out is a choice, because old messages then disappear.
  Future<void> _exit() async {
    final s = context.s;
    final pick = await choose<bool>(context, [
      (value: true, label: s('exitRoom'), icon: Icons.logout),
      (value: false, label: s('minimizeRoom'), icon: Icons.expand_more),
    ], title: s('exitTitle'));
    if (pick == null || !mounted) return;
    if (pick && !await attempt(context, _space.exit)) return;
    if (!mounted) return;
    if (pick) toast(context, s('exited'));
    context.canPop() ? context.pop() : context.go('/rooms');
  }

  Future<UserCard?> _pickMember() => showModalBottomSheet<UserCard>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .6,
        child: PagedList<Json>(
          lead: widget.kind == 'room'
              ? (_) => [
                  ListTile(
                    leading: const CircleAvatar(child: Text('🎤')),
                    title: Text(context.s('mics.all')),
                    subtitle: Text(context.s('mics.allNote')),
                    onTap: () => Navigator.pop(
                      context,
                      UserCard(
                        id: allMics,
                        publicId: '',
                        username: '',
                        displayName: context.s('mics.all'),
                      ),
                    ),
                  ),
                ]
              : null,
          path: '/${widget.kind}s/${widget.id}/members',
          parse: (j) => j,
          empty: context.s('noResults'),
          builder: (context, j, _) {
            final u = UserCard.fromJson(asJson(j['user']));
            return PersonTile(
              u,
              role: j['role'] as String?,
              onTap: () => Navigator.pop(context, u),
            );
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final async = ref.watch(spaceProvider(_key));
    ref.listen(spaceProvider(_key), (_, __) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeRead());
    });
    final st = async.valueOrNull;
    if (st == null || async.hasError) {
      return Scaffold(
        appBar: AppBar(),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(spaceProvider(_key)),
              )
            : loader,
      );
    }
    final space = st.space;
    final myId = ref.watch(myIdProvider);
    final unseen = ref.watch(unseenProvider);
    // The lively room shows coming and going as a passing line, not as rows that push the talk away.
    final quiet =
        space.isRoom &&
        space.joined &&
        ref.watch(roomStyleProvider) == 'lively';
    final messages = [
      ...waitingMessages(
        ref.watch(outboxProvider),
        st.log,
        space.id,
        myId,
        me: ref.watch(myCardProvider),
        role: space.role,
      ),
      for (final m in st.log.messages)
        if ((m.type == 'system' || !unseen.contains(m.senderId)) &&
            !(quiet && _comingGoing.contains(m.system?['key'])))
          m,
    ];
    final quoted = _editing ?? _replyTo;
    final typing = st.typing.values.toList();
    final muted =
        space.mutedUntil != null && space.mutedUntil!.isAfter(DateTime.now());
    final closed = !space.staff && (space.locked || space.readOnly);
    // Messages are for members only: a guest sees the door, never what is said inside.
    final open = space.joined;
    final entrance = st.entrance;
    final lively =
        space.isRoom && open && ref.watch(roomStyleProvider) == 'lively';
    final screen = Scaffold(
      backgroundColor: lively ? Colors.transparent : null,
      appBar: AppBar(
        backgroundColor: lively ? Colors.black.withValues(alpha: .18) : null,
        foregroundColor: lively ? Colors.white : null,
        elevation: lively ? 0 : null,
        titleSpacing: 0,
        title: InkWell(
          onTap: () => context.push('${space.path}/info'),
          child: Row(
            children: [
              SpaceImage(space, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      space.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleMedium?.copyWith(
                        color: lively ? Colors.white : null,
                      ),
                    ),
                    Text(
                      typing.isEmpty
                          ? space.isRoom
                                ? '${s('hereNow', {'n': context.number(space.here)})} · ${s('members', {'n': context.number(space.memberCount)})}'
                                : s('members', {
                                    'n': context.number(space.memberCount),
                                  })
                          : typing.length == 1
                          ? '${typing.first} ${s('typing')}'
                          : s('manyTyping', {
                              'n': context.number(typing.length),
                            }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelSmall?.copyWith(
                        color: typing.isEmpty
                            ? (lively ? Colors.white70 : context.colors.dim)
                            : (lively ? Neon.cyan : context.colors.accentText),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (lively) ...[
            IconButton(
              tooltip: s('rooms.favorites'),
              icon: Icon(
                space.favorite ? Icons.favorite : Icons.favorite_border,
                color: space.favorite ? Neon.pink : Colors.white,
              ),
              onPressed: () => attempt(
                context,
                () =>
                    _space.act(space.favorite ? 'DELETE' : 'PUT', '/favorite'),
              ),
            ),
            IconButton(
              tooltip: s('lively.share'),
              icon: const Icon(Icons.share_rounded),
              onPressed: () => attempt(context, () async {
                final l = asJson(
                  await ref.read(apiProvider).post('${space.path}/links', {}),
                );
                await Clipboard.setData(
                  ClipboardData(text: 'samar://join/room/${l['code']}'),
                );
              }, done: s('linkCopied')),
            ),
            HereFaces(space, onTap: () => showOnline(context, ref, space)),
          ] else if (space.isRoom && open)
            IconButton(
              tooltip: s('inRoom'),
              icon: const Icon(Icons.groups_outlined),
              onPressed: () => showOnline(context, ref, space),
            ),
          if (space.isRoom && open)
            IconButton(
              tooltip: s(lively ? 'lively.classic' : 'lively.lively'),
              icon: Icon(
                lively ? Icons.view_agenda_outlined : Icons.auto_awesome,
              ),
              onPressed: () => ref
                  .read(roomStyleProvider.notifier)
                  .set(lively ? 'classic' : 'lively'),
            ),
          if (space.isRoom && space.joined)
            IconButton(
              tooltip: s('games'),
              icon: const Icon(Icons.sports_esports_outlined),
              onPressed: () => showGames(context, ref, space),
            ),
          if (space.isRoom && space.joined)
            IconButton(
              tooltip: s('exitRoom'),
              icon: const Icon(Icons.logout),
              onPressed: _exit,
            ),
          IconButton(
            tooltip: s('details'),
            icon: const Icon(Icons.info_outline),
            onPressed: () => context.push('${space.path}/info'),
          ),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.miniEndFloat,
      floatingActionButton: _away
          ? LatestButton(
              () => _scroll.animateTo(
                0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
              ),
            )
          : null,
      body: Column(
        children: [
          if (space.isRoom && open) ...[
            AudioStage(space),
            WatchPanel(space),
            RadioBar(space, lively: lively),
            if (lively)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
                child: HeatBar(space.id),
              ),
            GamePanel(space),
          ],
          Expanded(
            child: DecoratedBox(
              decoration: lively
                  ? const BoxDecoration()
                  : wallDecoration(
                          ref.watch(wallpapersProvider)[space.id] ??
                              ref.read(wallpapersProvider)['*'],
                        ) ??
                        (space.isRoom && open && space.backgroundUrl != null
                            ? BoxDecoration(
                                image: DecorationImage(
                                  image: NetworkImage(space.backgroundUrl!),
                                  fit: BoxFit.cover,
                                  colorFilter: ColorFilter.mode(
                                    Colors.black.withValues(alpha: .35),
                                    BlendMode.darken,
                                  ),
                                ),
                              )
                            : BoxDecoration(gradient: gradientOf(space.theme))),
              child: Stack(
                children: [
                  if (!open)
                    JoinGate(space)
                  else if (messages.isEmpty)
                    EmptyState(
                      space.welcome.isEmpty ? s('sayHello') : space.welcome,
                    )
                  else
                    MessageList(
                      messages: messages,
                      hasOlder: st.log.hasOlder,
                      controller: _scroll,
                      myId: myId,
                      onActions: (m) => _actions(space, m),
                      autoTranslate: space.kind == 'room',
                      header: space.welcome.isEmpty
                          ? null
                          : Note(space.welcome),
                    ),
                  if (entrance != null)
                    Align(
                      alignment: Alignment.topCenter,
                      child: EntranceBanner(
                        UserCard.fromJson(asJson(entrance['user'])),
                        entrance['entry'] == null
                            ? null
                            : asJson(entrance['entry']),
                        partner: entrance['partner'] == null
                            ? null
                            : asJson(entrance['partner'])['name'] as String?,
                        key: ObjectKey(entrance),
                      ),
                    ),
                  if (entrance != null && _entranceArt(entrance) != null)
                    Positioned.fill(
                      child: EntranceArt(
                        _entranceArt(entrance)!,
                        key: ObjectKey(entrance),
                      ),
                    )
                  else if (entrance != null && _entranceFx(entrance) != null)
                    Positioned.fill(
                      child: FxOnce(
                        _entranceFx(entrance)!,
                        key: ObjectKey(entrance),
                        seconds: 4.5,
                      ),
                    ),
                  if (space.isRoom && open)
                    Positioned.fill(child: PartyStage(space.id)),
                  if (space.isRoom && open)
                    Positioned.fill(child: SoundBurstLayer(space.id)),
                  if (lively) Positioned.fill(child: ComingGoing(_key)),
                  if (space.isRoom && open)
                    Positioned.fill(child: HeartsLayer(space.id)),
                  if (space.isRoom && open)
                    Positioned.fill(child: GiftComboLayer(space.id)),
                  if (st.gift != null)
                    GiftEffect(st.gift!, key: ObjectKey(st.gift)),
                  if (st.boost != null) ...[
                    Positioned.fill(
                      child: FxOnce(
                        'boost',
                        key: ObjectKey(st.boost),
                        seconds: boostSeconds,
                      ),
                    ),
                    Align(
                      alignment: const Alignment(0, .35),
                      child: BoostBanner(st.boost!, key: ObjectKey(st.boost)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!space.joined)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  child: space.state == 'pending'
                      ? BusyButton(
                          primary: false,
                          label: s('cancelRequest'),
                          onPressed: () => _space.act('POST', '/leave'),
                        )
                      : BusyButton(
                          label: s(
                            space.joinMode == 'approval' &&
                                    space.state != 'invited'
                                ? 'askToJoin'
                                : 'join',
                          ),
                          onPressed: () => joinOrUnlock(context, _space.act),
                        ),
                ),
              ),
            )
          else if (muted || closed)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  muted
                      ? s('mutedUntil', {
                          'time': context.when(space.mutedUntil!),
                        })
                      : s(space.locked ? 'lockedNow' : 'readOnlyNow'),
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall,
                ),
              ),
            )
          else ...[
            if (space.isRoom) _RoomTools(space, lively: lively),
            Composer(
              place: widget.kind,
              placeId: widget.id,
              draftKey: spaceDraft(_key),
              onTyping: _space.typing,
              onSent: () {
                setState(() => _replyTo = null);
                if (_scroll.hasClients) _scroll.jumpTo(0);
              },
              onEdit: (text) => _space.edit(_editing!.id, text),
              onCancel: () => setState(() {
                _editing = null;
                _replyTo = null;
              }),
              quoted: _replyTo,
              editing: _editing,
              quotedText: quoted == null ? '' : messagePreview(context, quoted),
              pickGiftTarget: space.isRoom ? _pickMember : null,
              canAnnounce: space.can('announce'),
            ),
          ],
        ],
      ),
    );
    if (!lively) return screen;
    return Stack(
      children: [
        Positioned.fill(child: LivelyBackdrop(imageUrl: space.backgroundUrl)),
        screen,
      ],
    );
  }
}

/// The row of round tools above the box of a room: radio, games, who is here, the background, and hearts.
class _RoomTools extends ConsumerWidget {
  const _RoomTools(this.space, {required this.lively});
  final Space space;
  final bool lively;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final ctrl = ref.read(
      spaceProvider((kind: space.kind, id: space.id)).notifier,
    );
    final audio = ref.watch(audioProvider(space.id)).valueOrNull;
    final myId = ref.watch(myIdProvider);
    final tools = <Widget>[
      RoundTool(
        light: !lively,
        icon: Icons.radio_rounded,
        tooltip: s('radio.title'),
        color: space.radioOn ? Neon.pink : null,
        onTap: () => showRadio(context, ref, space),
      ),
      RoundTool(
        light: !lively,
        icon: Icons.sports_esports_rounded,
        tooltip: s('games'),
        onTap: () => showGames(context, ref, space),
      ),
      RoundTool(
        light: !lively,
        icon: Icons.groups_rounded,
        tooltip: s('inRoom'),
        onTap: () => showOnline(context, ref, space),
      ),
      if (audio?.session != null && audio?.link == AudioLink.on)
        RoundTool(
          light: !lively,
          icon: audio!.deaf
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
          tooltip: s(audio.deaf ? 'lively.speakerOn' : 'lively.speakerOff'),
          color: audio.deaf ? Neon.pink : null,
          onTap: () =>
              ref.read(audioProvider(space.id).notifier).setDeaf(!audio.deaf),
        ),
      if (audio?.seatOf(myId) != null)
        RoundTool(
          light: !lively,
          icon: Icons.emoji_emotions_rounded,
          tooltip: s('lively.react'),
          onTap: () => showReactions(context, ref, space.id),
        ),
      if (_boardOpen(space, audio?.seatOf(myId) != null))
        RoundTool(
          light: !lively,
          icon: Icons.campaign_rounded,
          tooltip: s('board.title'),
          onTap: () => showSoundBoard(context, ref, space),
        ),
      RoundTool(
        light: !lively,
        icon: Icons.celebration_rounded,
        tooltip: s('party.title'),
        color: space.party != null ? Neon.gold : null,
        onTap: () => showPartySheet(context, ref, space),
      ),
      if (space.can('editInfo'))
        RoundTool(
          light: !lively,
          icon: Icons.wallpaper_rounded,
          tooltip: s('lively.background'),
          onTap: () =>
              setRoomBackground(context, ctrl.act, space.backgroundUrl != null),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final t in tools) ...[t, const SizedBox(width: 8)],
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (_boardOpen(space, audio?.seatOf(myId) != null))
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ClapButton(space.id),
            ),
          HeartButton(space.id),
        ],
      ),
    );
  }
}

/// An entrance uploaded in the dashboard: its picture (and sound) instead of a drawn effect.
Json? _entranceArt(Json event) {
  final e = UserCard.fromJson(asJson(event['user'])).look.item('entrance');
  return (e?['art'] as String? ?? '').isEmpty ? null : e;
}

class EntranceArt extends ConsumerStatefulWidget {
  const EntranceArt(this.render, {super.key});
  final Json render;
  @override
  ConsumerState<EntranceArt> createState() => _EntranceArtState();
}

class _EntranceArtState extends ConsumerState<EntranceArt> {
  @override
  void initState() {
    super.initState();
    final sound = widget.render['sound'] as String?;
    if (sound != null && sound.isNotEmpty && ref.read(giftSoundsProvider)) {
      GiftAudio.forGift('', sound);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (context.still) return const SizedBox.shrink();
    return IgnorePointer(
      child: PlainGift(
        art: ArtView(widget.render['art'] as String),
        seconds: (widget.render['seconds'] as num?)?.toDouble() ?? 4.5,
        display: widget.render['display'] ?? 'large',
      ),
    );
  }
}

String? _entranceFx(Json event) =>
    UserCard.fromJson(asJson(event['user'])).look.item('entrance')?['effect']
        as String?;

/// Announces a person: their picture, their entrance from the store, and their own words in their own color.
class EntranceBanner extends StatelessWidget {
  const EntranceBanner(this.user, this.entry, {super.key, this.partner});

  /// The other half of this person, when both are here.
  final String? partner;
  final UserCard user;
  final Json? entry;

  @override
  Widget build(BuildContext context) {
    final emoji = user.look.item('entrance')?['value'] as String?;
    final words = entry?['text'] as String?;
    final color = colorsOf([entry?['color']]).firstOrNull;
    final name = user.look.styledName ?? user.displayName;
    final banner = Padding(
      padding: const EdgeInsets.all(12),
      child: Shine(
        every: 2400,
        child: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xF2141A2B), Color(0xF2313A5C)],
            ),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: const Color(0xFFDDB365), width: 1.2),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 18, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar.of(user, size: 40),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      partner == null
                          ? context.s('entered', {'name': name})
                          : context.s('enteredWith', {
                              'name': name,
                              'partner': partner!,
                            }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium?.copyWith(
                        color: Precious.light,
                      ),
                    ),
                    if (words != null)
                      Text(
                        words,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.titleMedium?.copyWith(
                          color: readable(
                            color ?? Precious.light,
                            const Color(0xFF232C48),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (emoji != null) ...[
                const SizedBox(width: 8),
                Text(emoji, style: const TextStyle(fontSize: 26)),
              ],
            ],
          ),
        ),
      ),
    );
    return IgnorePointer(
      child: context.still
          ? banner
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutBack,
              child: banner,
              builder: (_, v, child) => Transform.translate(
                offset: Offset((1 - v) * 260, 0),
                child: Opacity(opacity: v.clamp(0.0, 1.0), child: child),
              ),
            ),
    );
  }
}

/// Everything about the place: people, rules, controls for staff.
class SpaceInfoScreen extends ConsumerWidget {
  const SpaceInfoScreen(this.kind, this.id, {super.key});
  final String kind, id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final SpaceKey key = (kind: kind, id: id);
    final async = ref.watch(spaceProvider(key));
    final space = async.valueOrNull?.space;
    if (space == null) {
      return Scaffold(
        appBar: AppBar(),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(spaceProvider(key)),
              )
            : loader,
      );
    }
    final ctrl = ref.read(spaceProvider(key).notifier);
    final api = ref.read(apiProvider);
    final owner = space.role == 'owner' || space.rank > ownerRank(kind);
    Future<void> act(String m, String p, [Object? b]) =>
        attempt(context, () => ctrl.act(m, p, b));
    Widget link(IconData icon, String label, VoidCallback onTap) => ListTile(
      leading: Icon(icon),
      title: Text(s(label)),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
    Widget toggle(String label, bool value, String field) => SwitchListTile(
      title: Text(s(label)),
      value: value,
      onChanged: (v) => act('PATCH', '', {field: v}),
    );
    Future<void> image(String part) async {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 88,
      );
      if (file == null || !context.mounted) return;
      await attempt(context, () async {
        final media = await api.upload(
          File(file.path),
          purpose: 'space',
          mime: imageMime(file.path),
        );
        await ctrl.act('PUT', '/$part', {'mediaId': media});
      });
    }

    return Scaffold(
      appBar: AppBar(
        actions: [
          if (space.isRoom)
            IconButton(
              tooltip: s('rooms.favorites'),
              icon: Icon(space.favorite ? Icons.star : Icons.star_border),
              onPressed: () =>
                  act(space.favorite ? 'DELETE' : 'PUT', '/favorite'),
            ),
          IconButton(
            tooltip: s('report'),
            icon: const Icon(Icons.flag_outlined),
            onPressed: () =>
                showReport(context, targetType: kind, targetId: id),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          if (space.coverUrl != null)
            Image.network(space.coverUrl!, height: 110, fit: BoxFit.cover),
          const SizedBox(height: 12),
          Center(child: SpaceImage(space, size: 72)),
          const SizedBox(height: 12),
          Text(
            space.name,
            textAlign: TextAlign.center,
            style: context.text.headlineMedium,
          ),
          Text(
            '${s('members', {'n': context.number(space.memberCount)})}، ${s('join.${space.joinMode}')}',
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
          if ((space.json['keepDays'] as int? ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Text(
                s('keepDays', {
                  'n': context.number(space.json['keepDays'] as int),
                }),
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
            ),
          if (space.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(space.description, textAlign: TextAlign.center),
            ),
          if (space.rules.isNotEmpty)
            ExpansionTile(
              title: Text(s('rules')),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(space.rules),
                ),
              ],
            ),
          link(
            Icons.people_outline,
            'membersTitle',
            () => context.push('${space.path}/members'),
          ),
          if (space.joined) ...[
            link(
              Icons.photo_library_outlined,
              'sharedMedia',
              () => context.push('/shared${space.path}'),
            ),
            link(
              Icons.push_pin_outlined,
              'pinnedMessages',
              () => showPinned(context, ref, space.path, Message.fromSpace),
            ),
            link(
              Icons.wallpaper_outlined,
              'wall.title',
              () => pickWallpaper(context, ref, space.id),
            ),
            if (!space.isRoom)
              link(
                Icons.event_outlined,
                'events',
                () => context.push('${space.path}/events'),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.notifications_off_outlined),
              title: Text(s('silent')),
              value: space.silent,
              onChanged: (v) => act('PATCH', '/me', {'silent': v}),
            ),
          ],
          if (space.can('invite')) ...[
            link(Icons.person_add_alt, 'inviteFriends', () async {
              final me = ref.read(myIdProvider);
              final page = asJson(
                await api.get(
                  '/social/users/$me/friends',
                  query: {'limit': 50},
                ),
              );
              if (!context.mounted) return;
              final pick = await choose<String>(context, [
                for (final f in mapList(page['items'], UserCard.fromJson))
                  (value: f.id, label: f.displayName, icon: null),
              ], title: s('inviteFriends'));
              if (pick != null && context.mounted) {
                await attempt(
                  context,
                  () => api.post('${space.path}/invite', {
                    'userIds': [pick],
                  }),
                  done: s('invited'),
                );
              }
            }),
            link(Icons.link, 'createLink', () async {
              await attempt(context, () async {
                final l = asJson(await api.post('${space.path}/links', {}));
                await Clipboard.setData(
                  ClipboardData(text: 'samar://join/$kind/${l['code']}'),
                );
              }, done: s('linkCopied'));
            }),
          ],
          if (space.isRoom && space.joined) ...[
            const Divider(),
            link(
              Icons.sports_esports_outlined,
              'games',
              () => showGames(context, ref, space),
            ),
            link(
              Icons.event_outlined,
              'meets',
              () => context.push(
                '${space.path}/meets${space.can('announce') ? '?add=1' : ''}',
              ),
            ),
            if (space.can('audio'))
              link(
                Icons.live_tv,
                'watchTogether',
                () => startWatching(context, ref, space.id),
              ),
          ],
          if (space.can('boost')) ...[
            const Divider(),
            link(
              Icons.rocket_launch_outlined,
              space.boosted ? 'boostMore' : 'boost',
              () => context.push('${space.path}/boost'),
            ),
          ],
          if (space.can('editInfo')) ...[
            const Divider(),
            link(
              Icons.edit_outlined,
              'editInfo',
              () => context.push('${space.path}/edit', extra: space),
            ),
            link(Icons.image_outlined, 'changePhoto', () => image('image')),
            link(Icons.panorama_outlined, 'changeCover', () => image('cover')),
            if (space.isRoom)
              link(
                Icons.wallpaper_outlined,
                'lively.background',
                () => setRoomBackground(
                  context,
                  act,
                  space.backgroundUrl != null,
                ),
              ),
            toggle('lock', space.locked, 'locked'),
            if (space.isRoom && space.creatorId == ref.watch(myIdProvider))
              ListTile(
                leading: Icon(
                  space.hasPassword ? Icons.lock : Icons.lock_open_outlined,
                  color: space.hasPassword ? context.colors.warm : null,
                ),
                title: Text(s('roomPassword')),
                subtitle: Text(
                  s(space.hasPassword ? 'roomPasswordOn' : 'roomPasswordOff'),
                ),
                onTap: () => setRoomPassword(context, space, act),
              ),
            toggle('readOnly', space.readOnly, 'readOnly'),
            toggle('blockLinks', space.blockLinks, 'blockLinks'),
            SwitchListTile(
              title: Text(s('blockMedia')),
              value: space.blockedTypes.contains('media'),
              onChanged: (v) => act('PATCH', '', {
                'blockedTypes': [
                  ...space.blockedTypes.where((t) => t != 'media'),
                  if (v) 'media',
                ],
              }),
            ),
            ListTile(
              title: Text(s('slowMode')),
              trailing: Text(
                space.slowSeconds == 0
                    ? s('off')
                    : s('seconds', {'n': context.number(space.slowSeconds)}),
              ),
              onTap: () async {
                final pick = await choose<int>(context, [
                  (value: 0, label: s('off'), icon: null),
                  for (final n in const [5, 10, 30, 60, 300])
                    (
                      value: n,
                      label: s('seconds', {'n': context.number(n)}),
                      icon: null,
                    ),
                ], selected: space.slowSeconds);
                if (pick != null) await act('PATCH', '', {'slowSeconds': pick});
              },
            ),
          ],
          if (space.can('guard'))
            ListTile(
              leading: Icon(Icons.shield_outlined, color: context.colors.warm),
              title: Text(s('guard')),
              subtitle: Text(s('guardBody')),
              onTap: () => context.push('${space.path}/guard'),
            ),
          if (space.can('viewLog'))
            link(
              Icons.history,
              'modLog',
              () => context.push('${space.path}/log'),
            ),
          if (space.isRoom && space.creatorId == ref.watch(myIdProvider))
            ListTile(
              leading: Icon(
                Icons.admin_panel_settings_outlined,
                color: context.colors.warm,
              ),
              title: Text(s('creatorTools')),
              subtitle: Text(s('creatorToolsBody')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('${space.path}/creator'),
            ),
          const Divider(),
          if (space.isRoom)
            link(
              Icons.emoji_events_outlined,
              'roomTop',
              () => context.push('/leaderboard?room=${space.id}'),
            ),
          if (space.joined && space.role != 'owner')
            ListTile(
              leading: const Icon(Icons.person_off_outlined),
              title: Text(s(space.isRoom ? 'leaveRoom' : 'leave')),
              onTap: () async {
                if (await confirm(context, s('leave'), s('leaveBody')) &&
                    context.mounted) {
                  final ok = await attempt(
                    context,
                    () => api.post('${space.path}/leave'),
                  );
                  ref.invalidate(mySpacesProvider(kind));
                  if (ok && context.mounted) {
                    context.go(space.isRoom ? '/rooms' : '/groups');
                  }
                }
              },
            ),
          if (owner)
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined),
              title: Text(
                s('deletePlace'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () async {
                if (await confirm(
                      context,
                      s('deletePlace'),
                      s('deletePlaceBody'),
                    ) &&
                    context.mounted) {
                  final ok = await attempt(
                    context,
                    () => api.delete(space.path, {'confirm': 'DELETE'}),
                  );
                  ref.invalidate(mySpacesProvider(kind));
                  if (ok && context.mounted) {
                    context.go(space.isRoom ? '/rooms' : '/groups');
                  }
                }
              },
            ),
        ],
      ),
    );
  }
}

/// The room's creator, and only they: who holds which place, each list emptied on its own, or the room started over.
class CreatorToolsScreen extends ConsumerStatefulWidget {
  const CreatorToolsScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<CreatorToolsScreen> createState() => _CreatorToolsState();
}

class _CreatorToolsState extends ConsumerState<CreatorToolsScreen> {
  int _version = 0;
  String get _path => '/rooms/${widget.id}';

  static const _lists = [
    ('owners', Icons.workspace_premium_outlined),
    ('admins', Icons.shield_outlined),
    ('members', Icons.people_outline),
    ('bans', Icons.block),
  ];

  void _changed() {
    ref.invalidate(spaceProvider((kind: 'room', id: widget.id)));
    if (mounted) setState(() => _version++);
  }

  Future<void> _clear(String what, int n) async {
    final s = context.s;
    if (n == 0) return toast(context, s('listEmpty'));
    if (!await confirm(
          context,
          s('clear.$what'),
          s('clear.${what}Body', {'n': context.number(n)}),
          action: s(what == 'bans' ? 'liftAll' : 'clearAll'),
        ) ||
        !mounted) {
      return;
    }
    await attempt(context, () async {
      await ref.read(apiProvider).post('$_path/clear', {'what': what});
      _changed();
    }, done: s('done'));
  }

  Future<void> _reset() async {
    final s = context.s;
    if (!await confirm(
          context,
          s('resetRoom'),
          s('resetRoomBody'),
          action: s('resetRoom'),
        ) ||
        !mounted) {
      return;
    }
    await attempt(context, () async {
      await ref.read(apiProvider).post('$_path/reset', {'confirm': 'RESET'});
      _changed();
    }, done: s('resetDone'));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.colors;
    final danger = Theme.of(context).colorScheme.error;
    return Scaffold(
      appBar: AppBar(title: Text(s('creatorTools'))),
      body: FutureBuilder<dynamic>(
        key: ValueKey(_version),
        future: ref.read(apiProvider).get('$_path/lists'),
        initialData: ref.read(apiProvider).seen('$_path/lists'),
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorState(
              snap.error!,
              onRetry: () => setState(() => _version++),
            );
          }
          if (!snap.hasData) return loader;
          final counts = asJson(snap.data);
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  s('creatorToolsBody'),
                  style: context.text.bodySmall,
                ),
              ),
              for (final (what, icon) in _lists)
                ListTile(
                  leading: Icon(icon),
                  title: Text(s('list.$what')),
                  subtitle: Text(
                    s('peopleCount', {
                      'n': context.number(counts[what] as int),
                    }),
                  ),
                  // A tap shows the list; the button empties it.
                  onTap: () async {
                    await context.push('$_path/members?list=$what');
                    if (mounted) setState(() => _version++);
                  },
                  trailing: TextButton(
                    style: TextButton.styleFrom(foregroundColor: danger),
                    onPressed: () => _clear(what, counts[what] as int),
                    child: Text(s(what == 'bans' ? 'liftAll' : 'clearAll')),
                  ),
                ),
              const Divider(),
              ListTile(
                leading: Icon(Icons.restart_alt, color: c.warm),
                title: Text(s('resetRoom'), style: TextStyle(color: danger)),
                subtitle: Text(s('resetRoomHint')),
                onTap: _reset,
              ),
            ],
          );
        },
      ),
    );
  }
}

class SpaceMembersScreen extends ConsumerStatefulWidget {
  const SpaceMembersScreen(this.kind, this.id, {super.key, this.list});
  final String kind, id;

  /// From the creator's tools: owners, admins, members or bans.
  final String? list;
  @override
  ConsumerState<SpaceMembersScreen> createState() => _SpaceMembersState();
}

class _SpaceMembersState extends ConsumerState<SpaceMembersScreen> {
  late String _state = widget.list == 'bans' ? 'banned' : 'active';
  static const _roles = {
    'owners': 'owner,super_admin',
    'admins': 'admin,moderator',
    'members': 'member',
  };
  int _version = 0;
  String get _path => '/${widget.kind}s/${widget.id}';

  Future<void> _manage(Space space, Json member) => manageMember(
    context,
    ref,
    space,
    UserCard.fromJson(asJson(member['user'])),
    role: member['role'] as String,
    rank: member['rank'] as int,
    banned: _state == 'banned',
    muted:
        member['mutedUntil'] != null &&
        DateTime.parse(member['mutedUntil'] as String).isAfter(DateTime.now()),
    badges: mapList(member['badges'], (b) => b),
    onDone: () {
      if (mounted) setState(() => _version++);
    },
  );

  Future<void> _addByName(Space space) async {
    final initial = _state == 'banned'
        ? 'banned'
        : switch (widget.list) {
            'owners' => 'super_admin',
            'admins' => 'admin',
            _ => 'member',
          };
    final done = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _RosterDialog(space: space, path: _path, initial: initial),
    );
    if (done == true && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final space = ref
        .watch(spaceProvider((kind: widget.kind, id: widget.id)))
        .valueOrNull
        ?.space;
    if (space == null) return Scaffold(appBar: AppBar(), body: loader);
    final tabs = widget.list != null
        ? const <String>[]
        : [
            'active',
            if (space.can('approve')) 'pending',
            if (space.can('ban')) 'banned',
          ];
    final roles = _roles[widget.list];
    final canAdd = _state == 'banned'
        ? space.can('ban')
        : _state == 'active' && space.can('assignRoles');
    return Scaffold(
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              onPressed: () => _addByName(space),
              icon: const Icon(Icons.person_add_alt_1),
              label: Text(s('addByName')),
            )
          : null,
      appBar: AppBar(
        title: Text(
          s(widget.list == null ? 'membersTitle' : 'list.${widget.list}'),
        ),
      ),
      body: Column(
        children: [
          if (tabs.length > 1)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final t in tabs)
                    ChoiceChip(
                      label: Text(s('state.$t')),
                      selected: _state == t,
                      onSelected: (_) => setState(() => _state = t),
                    ),
                ],
              ),
            ),
          Expanded(
            child: PagedList<Json>(
              key: ValueKey('$_state$_version'),
              path: '$_path/members',
              query: {'state': _state, if (roles != null) 'roles': roles},
              parse: (j) => j,
              empty: s('noResults'),
              builder: (context, m, remove) {
                final u = UserCard.fromJson(asJson(m['user']));
                return PersonTile(
                  u,
                  role: m['role'] as String?,
                  subtitle: s('role.${m['role']}'),
                  onTap: () => _manage(space, m),
                  trailing: _state != 'pending'
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final b in mapList(m['badges'], (b) => b))
                              BadgeChip(b),
                          ],
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final yes in const [true, false])
                              IconButton(
                                tooltip: s(yes ? 'accept' : 'reject'),
                                icon: Icon(yes ? Icons.check : Icons.close),
                                onPressed: () => attempt(context, () async {
                                  await ref
                                      .read(apiProvider)
                                      .post(
                                        '$_path/requests/${u.id}/${yes ? 'approve' : 'reject'}',
                                      );
                                  remove();
                                }),
                              ),
                          ],
                        ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class SpaceLogScreen extends StatelessWidget {
  const SpaceLogScreen(this.path, {super.key});
  final String path;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.s('modLog'))),
    body: PagedList<Json>(
      path: '$path/log',
      parse: (j) => j,
      empty: context.s('noResults'),
      builder: (context, l, _) {
        String? name(String k) =>
            l[k] == null ? null : asJson(l[k])['displayName'] as String;
        final key = 'log.${l['action']}';
        return ListTile(
          title: Text(
            [
              name('actor') ?? '',
              context.s.has(key) ? context.s(key) : l['action'],
              if (name('target') != null) name('target'),
            ].join('، '),
          ),
          subtitle: Text(
            [
              context.when(DateTime.parse(l['createdAt'] as String).toLocal()),
              if ((l['reason'] as String).isNotEmpty) l['reason'],
            ].join('، '),
          ),
        );
      },
    ),
  );
}

class BoostScreen extends ConsumerWidget {
  const BoostScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final SpaceKey key = (kind: 'room', id: id);
    final until =
        ref.watch(spaceProvider(key)).valueOrNull?.space.json['boostedUntil']
            as String?;
    final balance =
        ref.watch(walletProvider).valueOrNull?['balance'] as int? ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(s('boost'))),
      body: FutureBuilder<dynamic>(
        future: api.get('/rooms/boost-packages'),
        initialData: api.seen('/rooms/boost-packages'),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          if (!snap.hasData) return loader;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(s('boostBody')),
              const SizedBox(height: 8),
              if (until != null)
                Text(
                  s('boostedUntil', {
                    'time':
                        '${context.day(DateTime.parse(until).toLocal())} ${context.time(DateTime.parse(until).toLocal())}',
                  }),
                  style: context.text.titleMedium,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('${s('balance')}  '),
                  CoinText(balance),
                  const Spacer(),
                  TextButton(
                    onPressed: () => context.push('/wallet'),
                    child: Text(s('buyCoins')),
                  ),
                ],
              ),
              for (final p in mapList(snap.data, (j) => j))
                _BoostTile(
                  p,
                  onBuy: (idempotencyKey) async {
                    await api.post('/rooms/$id/boosts', {
                      'packageId': p['id'],
                      'idempotencyKey': idempotencyKey,
                    });
                    ref.invalidate(spaceProvider(key));
                    ref.invalidate(walletProvider);
                    if (context.mounted) toast(context, s('boostDone'));
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}

class _BoostTile extends StatefulWidget {
  const _BoostTile(this.pack, {required this.onBuy});
  final Json pack;
  final Future<void> Function(String key) onBuy;
  @override
  State<_BoostTile> createState() => _BoostTileState();
}

class _BoostTileState extends State<_BoostTile> {
  String _key = newClientId();
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.rocket_launch_outlined),
    title: Text(localName(widget.pack, context.s.arabic)),
    subtitle: Align(
      alignment: AlignmentDirectional.centerStart,
      child: CoinText(widget.pack['price'] as int),
    ),
    trailing: BusyButton(
      compact: true,
      label: context.s('buy'),
      onPressed: () async {
        if (!await confirm(
          context,
          context.s('boost'),
          context.s('confirmBuy', {
            'name': localName(widget.pack, context.s.arabic),
            'price': context.number(widget.pack['price'] as int),
          }),
          action: context.s('buy'),
        )) {
          return;
        }
        await widget.onBuy(_key);
        _key = newClientId(); // the next press is a new purchase
      },
    ),
  );
}

class GroupEventsScreen extends ConsumerStatefulWidget {
  const GroupEventsScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<GroupEventsScreen> createState() => _GroupEventsState();
}

class _GroupEventsState extends ConsumerState<GroupEventsScreen> {
  late Future<dynamic> _events = _load();
  Future<dynamic> _load() =>
      ref.read(apiProvider).get('/groups/${widget.id}/events');
  void _again() => setState(() => _events = _load());

  Future<void> _create() async {
    final s = context.s;
    final title = await askText(context, s('eventTitle'), maxLength: 100);
    if (title == null || !mounted) return;
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 730)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 20, minute: 0),
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final ok = await attempt(
      context,
      () => ref.read(apiProvider).post('/groups/${widget.id}/events', {
        'title': title,
        'at': at.toUtc().toIso8601String(),
      }),
    );
    if (ok && mounted) _again();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final space = ref
        .watch(spaceProvider((kind: 'group', id: widget.id)))
        .valueOrNull
        ?.space;
    return Scaffold(
      appBar: AppBar(title: Text(s('events'))),
      floatingActionButton: space?.can('announce') == true
          ? FloatingActionButton(
              tooltip: s('createEvent'),
              onPressed: _create,
              child: const Icon(Icons.add),
            )
          : null,
      body: FutureBuilder<dynamic>(
        future: _events,
        builder: (context, snap) {
          if (snap.hasError) return ErrorState(snap.error!, onRetry: _again);
          if (!snap.hasData) return loader;
          final list = mapList(snap.data, (j) => j);
          if (list.isEmpty) return EmptyState(s('noEvents'));
          return ListView(
            children: [
              for (final e in list)
                SwitchListTile(
                  title: Text(e['title'] as String),
                  subtitle: Text(
                    '${context.day(DateTime.parse(e['at'] as String).toLocal())} ${context.time(DateTime.parse(e['at'] as String).toLocal())}، ${s('going', {'n': context.number(e['going'] as int)})}',
                  ),
                  value: e['mine'] as bool,
                  onChanged: (v) async {
                    await attempt(
                      context,
                      () => ref.read(apiProvider).put(
                        '/groups/${widget.id}/events/${e['id']}/going',
                        {'going': v},
                      ),
                    );
                    if (mounted) _again();
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Photos, sound and files shared in a chat, room or group.
class SharedMediaScreen extends StatelessWidget {
  const SharedMediaScreen(this.path, {super.key});
  final String path;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final parse = path.startsWith('/chats')
        ? Message.fromJson
        : Message.fromSpace;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s('sharedMedia')),
          bottom: TabBar(
            tabs: [
              Tab(text: s('photosVideos')),
              Tab(text: s('sounds')),
              Tab(text: s('documents')),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            for (final kind in const ['visual', 'audio', 'document'])
              if (path.startsWith('/chats/'))
                LocalMediaList(path.substring('/chats/'.length), kind)
              else
                PagedList<Message>(
                  path: '$path/media',
                  query: {'kind': kind},
                  parse: parse,
                  empty: s('noResults'),
                  builder: (context, m, _) {
                    final media = m.media;
                    if (media == null) return const SizedBox.shrink();
                    final thumb = media.thumbUrl;
                    return ListTile(
                      leading: thumb != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                thumb,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                              ),
                            )
                          : Icon(
                              kind == 'audio'
                                  ? Icons.audiotrack
                                  : Icons.description_outlined,
                            ),
                      title: Text(
                        media.name?.isNotEmpty == true
                            ? media.name!
                            : typeLabel(context, m.type),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(context.when(m.createdAt)),
                      onTap: () => kind == 'visual'
                          ? showMedia(context, media)
                          : openLink(context, media.url),
                    );
                  },
                ),
          ],
        ),
      ),
    );
  }
}

/// What each place calls its ranks. I can give any rank that is below my own.
const placeRanks = {
  'room': {'super_admin': 5, 'admin': 4, 'moderator': 2, 'member': 1},
  'group': {'admin': 3, 'moderator': 2, 'member': 1},
};
int ownerRank(String kind) => kind == 'room' ? 6 : 4;

/// Everything staff can do to one person here. The server checks each step again.
Future<void> manageMember(
  BuildContext context,
  WidgetRef ref,
  Space space,
  UserCard u, {
  required String role,
  required int rank,
  bool banned = false,
  bool? muted,
  List<Json>? badges,
  VoidCallback? onDone,
}) async {
  final s = context.s;
  if (u.id == ref.read(myIdProvider)) return;
  final api = ref.read(apiProvider);
  final p = '${space.path}/members/${u.id}';
  final below = space.rank > rank && u.id != space.json['ownerId'];
  final pick = await choose<String>(context, [
    (value: 'profile', label: s('viewProfile'), icon: Icons.person_outline),
    if (space.isRoom && !banned)
      (value: 'gift', label: s('sendGift'), icon: Icons.card_giftcard),
    if (below && !banned && space.can('assignRoles'))
      (value: 'role', label: s('changeRole'), icon: Icons.shield_outlined),
    if (!banned && space.can('assignBadges'))
      (
        value: 'badge',
        label: s('giveBadge'),
        icon: Icons.military_tech_outlined,
      ),
    if (below && !banned && space.can('mute'))
      (
        value: 'mute',
        label: s(muted == true ? 'unmuteMember' : 'muteMember'),
        icon: Icons.volume_off_outlined,
      ),
    if (below && !banned && space.can('kick'))
      (
        value: 'remove',
        label: s('removeMember'),
        icon: Icons.person_remove_outlined,
      ),
    if (below && space.can('ban'))
      (
        value: banned ? 'unban' : 'ban',
        label: s(banned ? 'unban' : 'banMember'),
        icon: Icons.block,
      ),
    if (!banned && role != 'owner' && space.rank >= ownerRank(space.kind))
      (value: 'owner', label: s('makeOwner'), icon: Icons.workspace_premium),
  ], title: u.displayName);
  if (pick == null || !context.mounted) return;
  Future<void> run(Future<dynamic> Function() call) async {
    if (await attempt(context, call, done: s('done'))) onDone?.call();
  }

  switch (pick) {
    case 'profile':
      context.push('/users/${u.id}');
    case 'gift':
      await showGifts(
        context,
        toId: u.id,
        toName: u.displayName,
        place: 'room',
        placeId: space.id,
      );
    case 'role':
      final next = await choose<String>(
        context,
        [
          for (final r in placeRanks[space.kind]!.entries)
            if (r.value < space.rank)
              (value: r.key, label: s('role.${r.key}'), icon: null),
        ],
        title: s('changeRole'),
        selected: role,
      );
      if (next != null && context.mounted) {
        await run(() => api.put('$p/role', {'role': next}));
      }
    case 'badge':
      await attempt(context, () async {
        final all = mapList(await api.get('${space.path}/badges'), (b) => b);
        if (!context.mounted) return;
        final has = {for (final b in badges ?? const <Json>[]) b['id']};
        final id = await choose<String>(context, [
          for (final b in all)
            (
              value: b['id'] as String,
              label:
                  '${b['icon']} ${localName(b, s.arabic)}${has.contains(b['id']) ? ' ✓' : ''}',
              icon: null,
            ),
        ], title: s('giveBadge'));
        if (id == null || !context.mounted) return;
        await run(
          () =>
              api.post('$p/badge', {'badgeId': id, 'give': !has.contains(id)}),
        );
      });
    case 'mute':
      final minutes = muted == true
          ? 0
          : await choose<int>(context, [
              for (final (n, key) in const [
                (10, 'min10'),
                (60, 'hour1'),
                (1440, 'day1'),
                (10080, 'week1'),
              ])
                (value: n, label: s(key), icon: null),
              if (muted == null)
                (value: 0, label: s('unmuteMember'), icon: null),
            ], title: s('muteMember'));
      if (minutes != null && context.mounted) {
        await run(() => api.post('$p/mute', {'minutes': minutes}));
      }
    case 'remove':
      await run(() => api.post('$p/remove', {}));
    case 'ban':
      final hours = await choose<int>(context, [
        for (final (n, key) in const [
          (1, 'hour1'),
          (24, 'day1'),
          (168, 'week1'),
          (0, 'forever'),
        ])
          (value: n, label: s(key), icon: null),
      ], title: s('banMember'));
      if (hours != null && context.mounted) {
        await run(() => api.post('$p/ban', {'hours': hours}));
      }
    case 'unban':
      await run(() => api.post('$p/unban', {}));
    case 'owner':
      if (await confirm(context, s('makeOwner'), s('makeOwnerBody')) &&
          context.mounted) {
        await run(() => api.post('${space.path}/transfer', {'userId': u.id}));
        ref.invalidate(spaceProvider((kind: space.kind, id: space.id)));
      }
  }
}

/// Who has the room open now. A tap opens the same menu as the list of members.
Future<void> showOnline(BuildContext context, WidgetRef ref, Space space) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .6,
          child: FutureBuilder<dynamic>(
            future: ref.read(apiProvider).get('${space.path}/online'),
            initialData: ref.read(apiProvider).seen('${space.path}/online'),
            builder: (sheet, snap) {
              if (snap.hasError) {
                return EmptyState(errorText(sheet, snap.error!));
              }
              if (!snap.hasData) return loader;
              final data = asJson(snap.data);
              return ListView(
                children: [
                  Section(
                    sheet.s('inRoomNow', {
                      'n': sheet.number(data['count'] as int),
                    }),
                  ),
                  for (final (i, (u, role)) in mapList(
                    data['users'],
                    (j) => (UserCard.fromJson(j), j['role'] as String?),
                  ).indexed)
                    Appear(
                      index: i,
                      child: PersonTile(
                        u,
                        role: role,
                        subtitle: role == null ? null : sheet.s('role.$role'),
                        onTap: () {
                          Navigator.pop(sheet);
                          context.push('/users/${u.id}');
                        },
                        trailing: u.id == ref.read(myIdProvider)
                            ? null
                            : IconButton(
                                tooltip: sheet.s('sendGift'),
                                icon: Icon(
                                  Icons.card_giftcard,
                                  color: sheet.colors.warm,
                                ),
                                onPressed: () {
                                  Navigator.pop(sheet);
                                  showGifts(
                                    context,
                                    toId: u.id,
                                    toName: u.displayName,
                                    place: 'room',
                                    placeId: space.id,
                                  );
                                },
                              ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );

/// What a guest sees instead of the chat: the room itself, who is in it now, and the way in.
class JoinGate extends StatelessWidget {
  const JoinGate(this.space, {super.key});
  final Space space;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.colors;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.bottomRight,
              children: [
                SpaceImage(space, size: 84),
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: c.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.canvas, width: 3),
                  ),
                  child: const Icon(Icons.lock, size: 16, color: Colors.white),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              space.name,
              textAlign: TextAlign.center,
              style: context.text.titleLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (space.isRoom)
                  _Chip(
                    Icons.circle,
                    s('hereNow', {'n': context.number(space.here)}),
                    const Color(0xFF2FA36B),
                  ),
                _Chip(
                  Icons.people_alt_outlined,
                  s('members', {'n': context.number(space.memberCount)}),
                  c.dim,
                ),
              ],
            ),
            if (space.description.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                space.description,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium,
              ),
            ],
            const SizedBox(height: 18),
            Text(
              space.state == 'pending' ? s('waitingApproval') : s('joinToSee'),
              textAlign: TextAlign.center,
              style: context.text.bodySmall?.copyWith(color: c.dim),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.label, this.color);
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withAlpha(28),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: icon == Icons.circle ? 9 : 15, color: color),
        const SizedBox(width: 6),
        Text(label, style: context.text.labelMedium),
      ],
    ),
  );
}

/// The words over the boost effect: who lifted the room and for how long.
class BoostBanner extends StatefulWidget {
  const BoostBanner(this.boost, {super.key});
  final Json boost;
  @override
  State<BoostBanner> createState() => _BoostBannerState();
}

class _BoostBannerState extends State<BoostBanner>
    with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5000),
  )..forward();

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final user = UserCard.fromJson(asJson(widget.boost['user']));
    final hours = widget.boost['hours'] as int? ?? 0;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _run,
        builder: (context, _) {
          final t = _run.value * 5;
          // In after the burst, a short bounce, then away.
          final show = t < 1.3
              ? 0.0
              : t < 1.8
              ? Curves.elasticOut.transform((t - 1.3) / .5)
              : t > 4.4
              ? 1 - (t - 4.4) / .6
              : 1.0;
          final shine = (t * .6) % 1;
          return Opacity(
            opacity: show.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: .6 + .4 * show,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 26),
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: SweepGradient(
                    transform: GradientRotation(t * 3),
                    colors: const [
                      Color(0xFFFFD36A),
                      Color(0xFFC084FC),
                      Color(0xFFFFF1C1),
                      Color(0xFF8B5CF6),
                      Color(0xFFFFD36A),
                    ],
                  ),
                  boxShadow: const [
                    BoxShadow(color: Color(0x99F59E0B), blurRadius: 28),
                  ],
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(
                      begin: Alignment(-1.6 + shine * 3.2, -1),
                      end: Alignment(-.6 + shine * 3.2, 1),
                      colors: const [
                        Color(0xFF2A1458),
                        Color(0xFF5B21B6),
                        Color(0xFF2A1458),
                      ],
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Avatar.of(user, size: 38),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '🚀 ${s('boostedBy', {'name': user.displayName})}',
                              style: context.text.titleSmall?.copyWith(
                                color: const Color(0xFFFFE9A8),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              s('boostedFor', {'n': context.number(hours)}),
                              style: context.text.labelMedium?.copyWith(
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Puts anyone on a list by username: a rank below mine, or a ban. They need not be in the room.
class _RosterDialog extends ConsumerStatefulWidget {
  const _RosterDialog({
    required this.space,
    required this.path,
    required this.initial,
  });
  final Space space;
  final String path, initial;
  @override
  ConsumerState<_RosterDialog> createState() => _RosterDialogState();
}

class _RosterDialogState extends ConsumerState<_RosterDialog> {
  final _name = TextEditingController();
  late String _role = widget.initial;
  int _hours = 0;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<String> get _choices => [
    if (widget.space.can('assignRoles'))
      for (final e in placeRanks[widget.space.kind]!.entries)
        if (e.value < widget.space.rank) e.key,
    if (widget.space.can('ban')) 'banned',
  ];

  Future<void> _save() async {
    final name = _name.text.trim().replaceFirst('@', '');
    if (name.length < 2) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).post('${widget.path}/roster', {
        'username': name,
        'role': _role,
        if (_role == 'banned') 'hours': _hours,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final choices = _choices;
    if (!choices.contains(_role) && choices.isNotEmpty) _role = choices.first;
    return AlertDialog(
      title: Text(s('addByName')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s('addByNameBody'), style: context.text.bodySmall),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            autofocus: true,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: s('username'),
              prefixText: '@',
              errorText: _error,
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in choices)
                ChoiceChip(
                  label: Text(s(r == 'banned' ? 'rosterBan' : 'role.$r')),
                  selected: _role == r,
                  onSelected: (_) => setState(() => _role = r),
                ),
            ],
          ),
          if (_role == 'banned') ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final h in const [0, 1, 24, 168])
                  ChoiceChip(
                    label: Text(
                      h == 0
                          ? s('forever')
                          : s('hours', {'n': context.number(h)}),
                    ),
                    selected: _hours == h,
                    onSelected: (_) => setState(() => _hours = h),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(s('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(s('add')),
        ),
      ],
    );
  }
}

/// Joins; a room closed with a password asks for it first.
Future<void> joinOrUnlock(
  BuildContext context,
  Future<dynamic> Function(String method, String tail, [Object? body]) act,
) async {
  try {
    await act('POST', '/join');
  } on ApiException catch (e) {
    if (e.code != 'ROOM_PASSWORD' || !context.mounted) rethrow;
    await showDialog<void>(
      context: context,
      builder: (_) => _PasswordDialog(
        unlock: (p) => act('POST', '/unlock', {'password': p}),
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.unlock});
  final Future<dynamic> Function(String password) unlock;
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false, _hide = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_text.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.unlock(_text.text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final warm = context.colors.warm;
    return AlertDialog(
      icon: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: warm.withValues(alpha: .14),
        ),
        child: Icon(Icons.lock_rounded, color: warm, size: 30),
      ),
      title: Text(s('roomLocked')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s('roomLockedBody'),
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            autofocus: true,
            obscureText: _hide,
            textAlign: TextAlign.center,
            onSubmitted: (_) => _go(),
            decoration: InputDecoration(
              hintText: s('password'),
              errorText: _error,
              suffixIcon: IconButton(
                icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _hide = !_hide),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(s('enter')),
        ),
      ],
    );
  }
}

/// The creator closes the room with a password, changes it, or opens it again.
Future<void> setRoomPassword(
  BuildContext context,
  Space space,
  Future<dynamic> Function(String method, String tail, [Object? body]) act,
) async {
  final s = context.s;
  final text = TextEditingController();
  final pick = await showDialog<String?>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(s('roomPassword')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(s('roomPasswordBody'), style: c.text.bodySmall),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            autofocus: true,
            maxLength: 32,
            decoration: InputDecoration(hintText: s('roomPasswordNew')),
          ),
        ],
      ),
      actions: [
        if (space.hasPassword)
          TextButton(
            onPressed: () => Navigator.pop(c, ''),
            child: Text(s('roomPasswordRemove')),
          ),
        TextButton(onPressed: () => Navigator.pop(c), child: Text(s('cancel'))),
        FilledButton(
          onPressed: () {
            if (text.text.trim().length >= 4)
              Navigator.pop(c, text.text.trim());
          },
          child: Text(s('save')),
        ),
      ],
    ),
  );
  text.dispose();
  if (pick == null || !context.mounted) return;
  await attempt(
    context,
    () => act('PUT', '/password', {'password': pick.isEmpty ? null : pick}),
    done: s(pick.isEmpty ? 'roomPasswordRemoved' : 'roomPasswordSaved'),
  );
}

const _comingGoing = {'here_in', 'here_out'};

/// The room lets me play the sound board: everyone, people on the stage, or staff.
bool _boardOpen(Space space, bool onStage) =>
    switch (space.json['board'] as String? ?? 'everyone') {
      'off' => false,
      'staff' => space.can('audio'),
      'stage' => onStage || space.can('audio'),
      _ => true,
    };

/// Who came in and who left, as a line that slides in at the side for a moment (the lively room).
class ComingGoing extends ConsumerStatefulWidget {
  const ComingGoing(this.spaceKey, {super.key});
  final SpaceKey spaceKey;
  @override
  ConsumerState<ComingGoing> createState() => _ComingGoingState();
}

class _ComingGoingState extends ConsumerState<ComingGoing> {
  final _lines = <(int, String, bool)>[];
  int _seen = -1;

  @override
  Widget build(BuildContext context) {
    ref.listen(spaceProvider(widget.spaceKey), (_, next) {
      final log = next.valueOrNull?.log.messages;
      if (log == null || log.isEmpty) return;
      final top = log.map((m) => m.seq).reduce(math.max);
      if (_seen < 0) {
        _seen = top; // what was there when I came in is not news
        return;
      }
      for (final m in log) {
        if (m.seq <= _seen || !_comingGoing.contains(m.system?['key']))
          continue;
        final id = m.seq;
        final name =
            '${m.system?['targetName'] ?? m.sender?.displayName ?? ''}';
        setState(() => _lines.add((id, name, m.system?['key'] == 'here_in')));
        Timer(const Duration(milliseconds: 2800), () {
          if (mounted) setState(() => _lines.removeWhere((l) => l.$1 == id));
        });
      }
      _seen = math.max(_seen, top);
    });
    return IgnorePointer(
      child: Align(
        alignment: const AlignmentDirectional(-1, .62),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in _lines.reversed.take(3))
              TweenAnimationBuilder<double>(
                key: ValueKey(l.$1),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.translate(
                  offset: Offset((1 - v) * -200, 0),
                  child: child,
                ),
                child: Container(
                  margin: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: LinearGradient(
                      colors: l.$3
                          ? [const Color(0xCC2AA876), const Color(0x993FD0FF)]
                          : [const Color(0x99404660), const Color(0x66404660)],
                    ),
                  ),
                  child: Text(
                    context.s(l.$3 ? 'lively.cameIn' : 'lively.wentOut', {
                      'name': l.$2,
                    }),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
