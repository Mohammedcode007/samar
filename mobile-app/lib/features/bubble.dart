import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/message_log.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../core/translate.dart';
import '../core/vault.dart';
import 'growth.dart' show featuresProvider;
import '../fx/engine.dart';
import '../shared/widgets.dart';
import '../shared/fancy_bubble.dart';
import 'chat_state.dart';
import 'chats_screen.dart';
import 'composer.dart';
import 'gifts.dart';
import 'invite_card.dart';
import 'emoji.dart';
import 'shared_post.dart';
import 'song_card.dart';
import 'media_view.dart';

const quickReactions = ['❤️', '😂', '👍', '😮', '😢', '🙏'];

/// Messages of any conversation, newest at the bottom.
class MessageList extends StatelessWidget {
  const MessageList({
    super.key,
    required this.messages,
    required this.hasOlder,
    required this.controller,
    required this.myId,
    required this.onActions,
    this.chat,
    this.selected = const {},
    this.onToggle,
    this.header,
    this.autoTranslate = false,
  });

  final List<Message> messages;
  final bool hasOlder;
  final ScrollController controller;
  final String myId;
  final void Function(Message) onActions;
  final Conversation? chat;

  /// Rooms only: messages in the other language translate by themselves, when the person turned it on.
  final bool autoTranslate;
  final Set<String> selected;

  /// Not null while several messages are being selected.
  final void Function(Message)? onToggle;

  /// Shown above the first message when everything is loaded.
  final Widget? header;

  @override
  Widget build(BuildContext context) => Consumer(
    // The writing in chats and rooms has its own size, set in the settings.
    builder: (context, ref, _) => ScaledText(
      factor: ref.watch(textSizesProvider).messages,
      child: Builder(
        builder: (context) {
          final stacks = photoStacks(messages);
          return ListView.builder(
            controller: controller,
            reverse: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: messages.length + (hasOlder || header != null ? 1 : 0),
            findChildIndexCallback: (key) {
              final i = messages.indexWhere((m) => ValueKey(m.clientId) == key);
              return i < 0 ? null : i;
            },
            itemBuilder: (context, i) {
              if (i == messages.length) return hasOlder ? loader : header!;
              final m = messages[i];
              // Photos sent together (up to three at a time) show as one stack, on the newest of them.
              final group = stacks[i];
              if (group != null && group.isEmpty) {
                return SizedBox.shrink(key: ValueKey(m.clientId));
              }
              final older = i + 1 < messages.length ? messages[i + 1] : null;
              final newDay = older == null
                  ? !hasOlder
                  : !sameDay(older.createdAt, m.createdAt);
              return Column(
                key: ValueKey(m.clientId),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (newDay) Note(context.day(m.createdAt)),
                  if (group != null)
                    PhotoStack(
                      group,
                      mine: m.senderId == myId,
                      room: chat == null,
                      onActions: onActions,
                      onToggle: onToggle,
                    )
                  else if (m.type == 'system')
                    SystemLine(m)
                  else if (m.type == 'song')
                    SongCard(m)
                  else
                    MessageBubble(
                      message: m,
                      chat: chat,
                      autoTranslate: autoTranslate,
                      mine: m.senderId == myId,
                      tight:
                          !newDay &&
                          older?.senderId == m.senderId &&
                          older?.type != 'system',
                      selected: selected.contains(m.id),
                      onTap: onToggle != null && m.state == SendState.sent
                          ? () => onToggle!(m)
                          : m.state == SendState.failed
                          ? () => onActions(m)
                          : null,
                      onLongPress: () => onActions(m),
                    ),
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

/// What happened in the place, told by the place itself: in the middle, never like a person's message. Each kind
/// has its own color and sign.
class SystemLine extends StatelessWidget {
  const SystemLine(this.message, {super.key});
  final Message message;

  static (IconData, Color) look(Json? system) {
    final value = system?['value'];
    const red = Color(0xFFE05563), orange = Color(0xFFE8912E);
    const green = Color(0xFF35A871), blue = Color(0xFF4A90D9);
    return switch (system?['key']) {
      'role' => (
        Icons.military_tech_outlined,
        Color(0xFF000000 | (rankColors[value] ?? 0x8A93A8)),
      ),
      'transfer' => (
        Icons.workspace_premium,
        Color(0xFF000000 | rankColors['owner']!),
      ),
      'mute' || 'guard_mute' => (Icons.volume_off_outlined, orange),
      'remove' ||
      'guard_kick' ||
      'team_remove' => (Icons.person_remove_outlined, orange),
      'ban' || 'guard_ban' || 'team_ban' => (Icons.block, red),
      'unmute' ||
      'unban' ||
      'unlocked' ||
      'read_all' ||
      'links_on' => (Icons.check_circle_outline, green),
      'guard_on' || 'guard_off' => (Icons.shield_outlined, blue),
      'locked' ||
      'read_only' ||
      'links_off' ||
      'slow_on' ||
      'slow_off' => (Icons.lock_outline, blue),
      _ => (Icons.info_outline, const Color(0xFF8A93A8)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final system = message.system;
    if (system?['key'] == 'joined' || system?['key'] == 'disappearing') {
      return Note(systemText(context, message));
    }
    if (system?['key'] == 'boosted') return BoostLine(message);
    if (system?['key'] == 'broadcast') return TeamNotice(message);
    if (system?['key'] == 'here_in' || system?['key'] == 'here_out') {
      final inside = system?['key'] == 'here_in';
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                inside ? Icons.login_rounded : Icons.logout_rounded,
                size: 13,
                color: inside ? const Color(0xFF2FA36B) : c.dim,
              ),
              const SizedBox(width: 5),
              Text(
                systemText(context, message),
                style: context.text.labelSmall?.copyWith(color: c.dim),
              ),
            ],
          ),
        ),
      );
    }
    final (icon, color) = look(system);
    final ink = readable(color, c.canvas);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 28),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Color.alphaBlend(color.withAlpha(34), c.canvas),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withAlpha(150)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: ink),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                systemText(context, message),
                textAlign: TextAlign.center,
                style: context.text.labelMedium?.copyWith(color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class Note extends StatelessWidget {
  const Note(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: context.colors.ember
          ? context.text.labelMedium?.copyWith(color: context.colors.good)
          : context.text.bodySmall,
    ),
  );
}

/// One row of the action sheet: value, text key, icon, whether to show it.
typedef BubbleAction = (String, String, IconData, bool);

/// Reactions on top, then what is possible. Returns 'react:😀' or one of the values.
Future<String?> messageSheet(
  BuildContext context,
  Message m,
  List<BubbleAction> actions, {
  bool reactions = true,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (reactions && !m.deleted)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (final e in quickReactions)
                  IconButton(
                    onPressed: () => Navigator.pop(context, 'react:$e'),
                    icon: Text(e, style: const TextStyle(fontSize: 26)),
                  ),
              ],
            ),
          for (final (value, label, icon, show) in actions)
            if (show)
              ListTile(
                leading: Icon(icon),
                title: Text(context.s(label)),
                onTap: () => Navigator.pop(context, value),
              ),
        ],
      ),
    ),
  ),
);

/// What can be done with a message that has not left the phone yet.
Future<void> outboxSheet(BuildContext context, WidgetRef ref, Message m) async {
  final s = context.s;
  final outbox = ref.read(outboxProvider.notifier);
  final pick = await choose<String>(context, [
    if (m.state == SendState.failed)
      (value: 'retry', label: s('retry'), icon: Icons.refresh),
    (value: 'discard', label: s('discard'), icon: Icons.delete_outline),
  ], title: m.error == 'file' ? null : m.error);
  if (pick == 'retry') outbox.retry(m.clientId);
  if (pick == 'discard') outbox.discard(m.clientId);
}

/// Whether the team left translation on (dashboard ← settings).
bool translationOn(WidgetRef ref) =>
    ref.watch(featuresProvider).valueOrNull?['translation'] != false;

/// Translates one message on this phone and shows it under the message. Tapped again, it hides it.
/// The languages this server translates (dashboard: Arabic and English).
List<String> translateLanguagesOf(WidgetRef ref) =>
    (ref.read(featuresProvider).valueOrNull?['translateLanguages'] as List?)
        ?.cast<String>() ??
    fallbackLanguages;

/// Asked once, nicely: which language should messages be translated into. Changed later in Me ← Translation.
Future<String?> pickTranslateLanguage(BuildContext context, WidgetRef ref) {
  final langs = translateLanguagesOf(ref);
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final s = context.s;
      final c = context.colors;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(Icons.translate_rounded, size: 34, color: c.accentText),
              const SizedBox(height: 8),
              Text(
                s('translatePickTitle'),
                textAlign: TextAlign.center,
                style: context.text.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                s('translatePickBody'),
                textAlign: TextAlign.center,
                style: context.text.bodySmall?.copyWith(color: c.dim),
              ),
              const SizedBox(height: 18),
              for (final code in langs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: c.raised,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => Navigator.pop(context, code),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: c.accent.withAlpha(40),
                              child: Text(
                                code.toUpperCase(),
                                style: context.text.labelMedium?.copyWith(
                                  color: c.accentText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                languageNames[code] ?? code,
                                style: context.text.titleSmall,
                              ),
                            ),
                            Icon(Icons.chevron_left, color: c.dim),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> translateMessage(
  BuildContext context,
  WidgetRef ref,
  Message m, {
  bool private = false,
}) async {
  final notes = ref.read(translationsProvider.notifier);
  if (ref.read(translationsProvider).containsKey(m.id)) {
    notes.hide(m.id);
    return;
  }
  // The first time only: which language. After that every message translates in one tap.
  var to = ref.read(translateChoiceProvider).to;
  if (to.isEmpty) {
    final picked = await pickTranslateLanguage(context, ref);
    if (picked == null || !context.mounted) return;
    ref.read(translateChoiceProvider.notifier).set(to: picked);
    to = picked;
  }
  // A private message is encrypted: say once that translating sends its words to our server.
  if (private && !ref.read(translateChoiceProvider).privateOk) {
    final s = context.s;
    if (!await confirm(context, s('translation'), s('translatePrivateNote'))) {
      return;
    }
    ref.read(translateChoiceProvider.notifier).set(privateOk: true);
  }
  if (!context.mounted) return;
  try {
    final done = await notes.translate(
      m.id,
      m.text,
      to,
      translateLanguagesOf(ref),
    );
    if (!done && context.mounted) toast(context, context.s('translateSame'));
  } catch (e) {
    if (context.mounted) toast(context, errorText(context, e));
  }
}

TextDirection directionOf(String text) {
  final first = RegExp(r'\p{L}', unicode: true).firstMatch(text)?.group(0);
  if (first == null) return TextDirection.rtl;
  final code = first.runes.first;
  final rtl =
      (code >= 0x590 && code <= 0x8FF) || (code >= 0xFB1D && code <= 0xFEFC);
  return rtl ? TextDirection.rtl : TextDirection.ltr;
}

final _url = RegExp(r'https://[^\s<>"]+');
String? firstLink(String text) => _url.firstMatch(text)?.group(0);

Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  // Only web pages: a message must not start other apps or run anything.
  if (uri == null || uri.scheme != 'https') return;
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, context.s('cannotOpen'));
}

final linkPreviewProvider = FutureProvider.family<Json?, String>((
  ref,
  url,
) async {
  try {
    return asJson(
      await ref
          .read(apiProvider)
          .get('/tools/link-preview', query: {'url': url}),
    );
  } on ApiException {
    return null;
  }
});

class LinkCard extends ConsumerWidget {
  const LinkCard(this.url, {super.key, this.color});
  final String url;
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(linkPreviewProvider(url)).valueOrNull;
    final fg = color ?? context.colors.ink;
    final image = p?['imageUrl'] as String?;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: fg.withAlpha(20),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openLink(context, url),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (image != null)
                CachedNetworkImage(
                  imageUrl: image,
                  height: 130,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (p != null)
                      Text(
                        p['title'] as String,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.text.labelLarge?.copyWith(color: fg),
                      ),
                    Text(
                      p?['site'] as String? ?? url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: context.text.labelSmall?.copyWith(color: fg),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class MessageBubble extends ConsumerWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    this.chat,
    this.tight = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.autoTranslate = false,
  });

  final Message message;

  /// Set in private chats only: receipts and the other person's name come from it.
  final Conversation? chat;
  final bool mine, tight, selected, autoTranslate;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final m = message;
    final sender = m.sender;
    final me = ref.watch(meLookProvider);
    final look = mine ? me : sender?.look ?? chat?.peer.look;
    final bubbleLook = look?.item('bubble');
    final gradient = gradientOf(bubbleLook);
    // VIP bubbles: a gold edge and a small moving shield on the corner.
    final edge = gradient == null
        ? null
        : colorsOf([bubbleLook?['border']]).firstOrNull;
    final ornament = gradient == null ? null : bubbleLook?['art'] as String?;
    // Store bubbles are dark by rule, so white text is always readable on them.
    final fg = gradient != null
        ? Colors.white
        : mine
        ? c.ink
        : c.ink;
    final soft = gradient != null ? fg.withAlpha(200) : c.dim;
    final ink = colorsOf([
      m.style?['color'] ?? look?.item('message_color')?['color'],
    ]).firstOrNull;
    // The new design: full pills, like the mockup. The classic keeps the pointed corner.
    final round = Radius.circular(c.ember ? 22 : 16),
        point = Radius.circular(c.ember ? 22 : 4);
    final reply = m.replyTo;
    // Only emojis: written big with no bubble around them; one alone comes alive.
    final emojis = m.type == 'text' && !m.deleted && m.replyTo == null
        ? emojiOnly(m.text)
        : 0;
    final bare = (m.type == 'sticker' || emojis > 0) && !m.deleted;
    final body = context.text.bodyLarge!.copyWith(
      // On a bubble from the store the writing stays white, because its colors were chosen for that.
      color: ink == null || gradient != null
          ? fg
          : readable(ink, mine ? c.mine : c.panel),
      fontWeight: m.style?['bold'] == true ? FontWeight.w600 : null,
      fontStyle: m.style?['italic'] == true ? FontStyle.italic : null,
    );
    // In a room everyone, me too, writes under a name and a picture; mine stand on the other side.
    final side = mine;
    final showSender = chat == null && !tight && sender != null;
    final counts = chat != null
        ? {for (final r in m.reactions) r.emoji: 1}
        : m.counts;

    final bubble = Column(
      crossAxisAlignment: side
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        if (showSender)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The rank shows on the picture; beside the name stands only what the person chose.
                Flexible(
                  child: NameText.of(
                    sender,
                    style: c.ember
                        ? context.text.labelMedium?.copyWith(
                            color: c.accentText,
                          )
                        : context.text.labelMedium,
                  ),
                ),
              ],
            ),
          ),
        _Ornament(
          art: ornament,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth:
                  MediaQuery.sizeOf(context).width * (chat == null ? .8 : .76),
            ),
            child: _Skin(
              fancy: bare || !FancyBubble.fits(bubbleLook) ? null : bubbleLook,
              mine: side,
              decoration: bare
                  ? const BoxDecoration()
                  : BoxDecoration(
                      color: mine ? c.mine : c.other ?? c.panel,
                      gradient: gradient,
                      border: m.announcement
                          ? Border.all(color: c.warm, width: 1.5)
                          // Someone named me here: it stands out.
                          : chat == null &&
                                !mine &&
                                (m.raw?['mentions'] as List?)?.contains(
                                      ref.watch(myIdProvider),
                                    ) ==
                                    true
                          ? Border.all(color: c.accent, width: 1.5)
                          : edge != null && !bare
                          ? Border.all(color: edge, width: 1.4)
                          : null,
                      borderRadius: BorderRadiusDirectional.only(
                        topStart: round,
                        topEnd: round,
                        bottomStart: side ? round : point,
                        bottomEnd: side ? point : round,
                      ),
                    ),
              child: Padding(
                padding: bare
                    ? EdgeInsets.zero
                    : c.ember
                    ? const EdgeInsets.fromLTRB(16, 9, 16, 6)
                    : const EdgeInsets.fromLTRB(11, 6, 11, 4),
                child: IntrinsicWidth(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (m.forwarded && !m.deleted)
                        Text(
                          context.s('forwarded'),
                          style: context.text.labelSmall?.copyWith(color: soft),
                        ),
                      if (m.announcement)
                        Text(
                          context.s('announcement'),
                          style: context.text.labelSmall?.copyWith(color: soft),
                        ),
                      if (reply != null)
                        _Quote(
                          reply,
                          color: fg,
                          name:
                              reply['senderName'] as String? ??
                              (reply['senderId'] == chat?.peer.id
                                  ? chat!.peer.displayName
                                  : ref.watch(meProvider)?.displayName ?? ''),
                        ),
                      ..._content(context, ref, fg, soft, body),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (m.pinned)
                            Icon(Icons.push_pin, size: 12, color: soft),
                          if (m.expiresAt != null)
                            Icon(Icons.timer_outlined, size: 12, color: soft),
                          Text(
                            ' ${m.edited && !m.deleted ? '${context.s('edited')} ' : ''}${context.time(m.createdAt)} ',
                            style: context.text.labelSmall?.copyWith(
                              color: bare ? c.dim : soft,
                            ),
                          ),
                          if (mine && m.state != SendState.failed)
                            chat != null
                                ? Ticks(
                                    m,
                                    chat!,
                                    color: soft,
                                    lit: c.accentText,
                                  )
                                // In rooms a message on its way already looks sent: no clock.
                                : Icon(
                                    Icons.done,
                                    size: 14,
                                    color: bare ? c.dim : soft,
                                  ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (m.state == SendState.failed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.s('notSent'),
              style: context.text.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (counts.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 2),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: c.panel,
              border: Border.all(color: c.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              counts.entries
                  .map(
                    (e) =>
                        '${e.key}${e.value > 1 ? ' ${context.number(e.value)}' : ''}',
                  )
                  .join('  '),
              style: const TextStyle(fontSize: 14),
            ),
          ),
      ],
    );

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ColoredBox(
        color: selected ? c.accent.withAlpha(40) : Colors.transparent,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, tight ? 2 : 10, 12, 0),
          child: chat != null
              ? Align(
                  alignment: mine
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  child: bubble,
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: mine
                      ? MainAxisAlignment.end
                      : MainAxisAlignment.start,
                  children: [
                    if (mine) Flexible(child: bubble),
                    SizedBox(
                      width: 52,
                      child: showSender
                          ? InkWell(
                              onTap: () => context.push('/users/${sender.id}'),
                              child: Align(
                                alignment: mine
                                    ? AlignmentDirectional.topEnd
                                    : AlignmentDirectional.topStart,
                                // Bigger in rooms, where faces matter more than in a private chat.
                                child: Avatar.of(
                                  sender,
                                  size: 42,
                                  role: m.role,
                                ),
                              ),
                            )
                          : null,
                    ),
                    if (!mine) Flexible(child: bubble),
                  ],
                ),
        ),
      ),
    );
  }

  Future<void> _openOnce(BuildContext context, WidgetRef ref) async {
    final local = message.media;
    if (message.raw?['e2e'] is Map) {
      // Encrypted: it is opened from this phone, then the phone and the server forget it.
      if (local == null || local.url.isEmpty) {
        toast(context, context.s('e2eFileComing'));
        return;
      }
      await attempt(context, () async {
        await ref
            .read(apiProvider)
            .post(
              '/chats/${message.conversationId}/messages/${message.id}/viewed',
            );
        if (context.mounted) await showMedia(context, local);
        await ref.read(vaultProvider).forgetFile(local.id);
      });
      return;
    }
    await attempt(context, () async {
      final media = MediaFile.fromJson(
        asJson(
          await ref
              .read(apiProvider)
              .post(
                '/chats/${message.conversationId}/messages/${message.id}/open',
              ),
        ),
      );
      if (context.mounted) showMedia(context, media);
    });
  }

  List<Widget> _content(
    BuildContext context,
    WidgetRef ref,
    Color fg,
    Color soft,
    TextStyle body,
  ) {
    final m = message;
    if (m.raw?['e2e'] is Map && (m.raw!['e2e'] as Map)['locked'] == true) {
      return [
        Text(
          '🔒 ${context.s('e2eLocked')}',
          style: context.text.bodyMedium?.copyWith(
            color: soft,
            fontStyle: FontStyle.italic,
          ),
        ),
      ];
    }
    if (m.deleted) {
      return [
        Text(
          context.s('deletedMessage'),
          style: context.text.bodyMedium?.copyWith(
            color: soft,
            fontStyle: FontStyle.italic,
          ),
        ),
      ];
    }
    final link = firstLink(m.text);
    final Widget? original = m.text.isEmpty
        ? null
        // In rooms an @name stands out and opens that person.
        : chat == null && m.text.contains('@')
        ? RichPostText(m.text, style: body)
        : Text(
            m.text,
            style: body,
            // Each message follows its own language, whatever the app language is.
            textDirection: directionOf(m.text),
          );
    // A translation stands under the words it translates, in a soft card of its own.
    final note = ref.watch(translationsProvider)[m.id];
    if (original != null &&
        note == null &&
        !mine &&
        autoTranslate && // automatic only in rooms; a private message only when asked
        m.state == SendState.sent &&
        ref.watch(translateChoiceProvider).auto &&
        translationOn(ref)) {
      final to = ref.read(translateTargetProvider);
      final all = translateLanguagesOf(ref);
      Future.microtask(
        () =>
            ref.read(translationsProvider.notifier).auto(m.id, m.text, to, all),
      );
    }
    final Widget? text = original == null || note == null
        ? original
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              original,
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                alignment: AlignmentDirectional.topStart,
                child: TranslationCard(
                  note,
                  body: body,
                  fg: fg,
                  soft: soft,
                  onClose: () =>
                      ref.read(translationsProvider.notifier).hide(m.id),
                ),
              ),
            ],
          );
    if (m.viewOnce && m.state == SendState.sent) {
      final can = !mine && !m.viewed;
      return [
        InkWell(
          onTap: can ? () => _openOnce(context, ref) : null,
          child: Row(
            children: [
              Icon(
                m.viewed ? Icons.visibility_off_outlined : Icons.filter_1,
                color: fg,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.s(
                    m.viewed
                        ? 'viewOnceDone'
                        : mine
                        ? 'viewOnce'
                        : 'viewOnceOpen',
                  ),
                  style: body,
                ),
              ),
            ],
          ),
        ),
        if (text != null) text,
      ];
    }
    final contact = m.contact;
    final emojis = m.type == 'text' && m.replyTo == null
        ? emojiOnly(m.text)
        : 0;
    return switch (m.type) {
      'text' when emojis > 0 => [
        Align(
          alignment: mine
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: BigEmoji(m.text, moving: emojis == 1),
        ),
      ],
      'text' => [
        if (text != null) text,
        if (link != null) LinkCard(link, color: fg),
      ],
      'sticker' => [
        Align(
          alignment: mine
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: StickerView(m.sticker ?? '🙂'),
        ),
      ],
      'poll' => [
        if (m.poll != null)
          PollView(m.poll!, color: fg)
        else
          Text(context.s('poll'), style: body),
      ],
      'invite' => [InviteCard(m, mine: mine)],
      'tweet' when m.tweet != null => [SharedPostCard(m.tweet!, color: fg)],
      'gift' => [
        Center(child: GiftIcon(m.gift!, size: 64, animate: true)),
        if (m.gift!['toName'] != null)
          Text(
            context.s('giftFromTo', {
              'from': m.sender?.displayName ?? context.s('you'),
              'to': m.gift!['toName'] as String,
            }),
            textAlign: TextAlign.center,
            style: body,
          ),
        Text(
          [
            localName(m.gift!, context.s.arabic),
            if ((m.gift!['quantity'] as int? ?? 1) > 1)
              '×${context.number(m.gift!['quantity'] as int)}',
          ].join(' '),
          textAlign: TextAlign.center,
          style: context.text.titleMedium?.copyWith(
            color: fg == Colors.white
                ? fg
                : readable(
                    rarityColor(m.gift!['rarity'] as String?),
                    mine ? context.colors.mine : context.colors.panel,
                  ),
          ),
        ),
      ],
      'image' => [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Photo(
            m,
            ref.read(outboxProvider.notifier).progress,
            wide: chat == null,
          ),
        ),
        if (text != null) text,
      ],
      'video' => [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Photo(
            m,
            ref.read(outboxProvider.notifier).progress,
            video: true,
            wide: chat == null,
          ),
        ),
        if (text != null) text,
      ],
      'voice' || 'audio' when m.media != null => [
        if (m.type == 'audio') Text(m.media!.name ?? '', style: body),
        AudioTile(
          m.media!.url,
          color: fg,
          seconds: (m.media!.json['duration'] as num?)?.toDouble(),
          voice: m.type == 'voice',
        ),
      ],
      'contact' when contact != null => [
        InkWell(
          onTap: () => context.push('/users/${contact.id}'),
          child: Row(
            children: [
              Avatar.of(contact, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: NameText(
                  contact.displayName,
                  verified: contact.verified,
                  style: context.text.titleMedium?.copyWith(color: fg),
                ),
              ),
            ],
          ),
        ),
      ],
      'location' when m.location != null => [
        InkWell(
          onTap: () => openLink(
            context,
            'https://www.google.com/maps/search/?api=1&query=${m.location!['lat']},${m.location!['lng']}',
          ),
          child: _fileRow(
            Icons.place_outlined,
            m.location!['label'] as String? ?? context.s('location'),
            fg,
            body,
          ),
        ),
      ],
      _ => [
        InkWell(
          onTap: m.media == null ? null : () => openLink(context, m.media!.url),
          child: _fileRow(
            m.type == 'voice' || m.type == 'audio'
                ? Icons.mic_none
                : Icons.description_outlined,
            m.media?.name ?? context.s(m.type),
            fg,
            body,
          ),
        ),
        if (text != null) text,
      ],
    };
  }

  Widget _fileRow(IconData icon, String label, Color fg, TextStyle body) => Row(
    children: [
      Icon(icon, color: fg),
      const SizedBox(width: 8),
      Expanded(child: Text(label, style: body)),
    ],
  );
}

class _Quote extends StatelessWidget {
  const _Quote(this.reply, {required this.name, required this.color});
  final Json reply;
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final type = reply['type'] as String;
    final text = reply['deleted'] == true
        ? context.s('deletedMessage')
        : (reply['text'] as String).isNotEmpty
        ? reply['text'] as String
        : typeLabel(context, type);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.labelMedium?.copyWith(color: color),
          ),
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

Future<void> showMedia(BuildContext context, MediaFile media) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => media.kind == 'video'
            ? VideoScreen(media.url)
            : PhotoViewer(media.url),
      ),
    );

class Photo extends StatelessWidget {
  const Photo(
    this.message,
    this.progress, {
    super.key,
    this.video = false,
    this.wide = false,
    this.box,
  });
  final Message message;
  final ValueNotifier<Map<String, double>> progress;
  final bool video, wide;

  /// A fixed size, for the cards of a photo stack.
  final Size? box;

  @override
  Widget build(BuildContext context) {
    final media = message.media;
    final local = message.localPath;
    // Rooms show pictures a little bigger: the room is where people look at them together.
    final width =
        box?.width ?? MediaQuery.sizeOf(context).width * (wide ? .74 : .66);
    // The size is known before the picture loads, so the list does not jump.
    final height = box?.height ?? width / (media?.aspect ?? 1).clamp(.6, 1.8);
    final broken = ColoredBox(
      color: context.colors.raised,
      child: Icon(
        video ? Icons.videocam_outlined : Icons.broken_image_outlined,
        color: context.colors.dim,
      ),
    );
    var shown = video ? media?.thumbUrl : media?.url;
    // An encrypted photo opened on this phone; an empty address means it is still arriving.
    final file = shown != null && shown.startsWith('/') ? shown : null;
    if (shown != null && (shown.isEmpty || file != null)) shown = null;
    final arriving = media != null && media.url.isEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(box != null ? 18 : 12),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (file != null)
              Image.file(
                File(file),
                fit: BoxFit.cover,
                cacheWidth: 800,
                errorBuilder: (_, __, ___) => broken,
              )
            else if (arriving)
              ColoredBox(
                color: context.colors.raised,
                child: const Center(child: CircularProgressIndicator()),
              )
            else if (shown != null)
              CachedNetworkImage(
                imageUrl: shown,
                fit: BoxFit.cover,
                memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                placeholder: (_, __) =>
                    ColoredBox(color: context.colors.raised),
                errorWidget: (_, __, ___) => broken,
              )
            else if (local != null && !video)
              Image.file(
                File(local),
                fit: BoxFit.cover,
                cacheWidth: 800,
                errorBuilder: (_, __, ___) => broken,
              )
            else
              broken,
            if (video && media != null && !arriving)
              const Icon(Icons.play_circle, color: Colors.white, size: 56),
            if (media != null && !arriving)
              Semantics(
                button: true,
                label: context.s(video ? 'video' : 'photo'),
                child: InkWell(onTap: () => showMedia(context, media)),
              ),
            if (message.state == SendState.sending)
              Center(
                child: ValueListenableBuilder<Map<String, double>>(
                  valueListenable: progress,
                  builder: (_, p, __) =>
                      CircularProgressIndicator(value: p[message.clientId]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PhotoViewer extends StatelessWidget {
  const PhotoViewer(this.url, {super.key});
  final String url;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: InteractiveViewer(
      maxScale: 5,
      child: SizedBox.expand(
        child: url.startsWith('/')
            ? Image.file(File(url), fit: BoxFit.contain)
            : CachedNetworkImage(imageUrl: url, fit: BoxFit.contain),
      ),
    ),
  );
}

/// The line a boost leaves in the chat: it keeps a slow shine of its own, so it stands out among the others.
class BoostLine extends StatefulWidget {
  const BoostLine(this.message, {super.key});
  final Message message;
  @override
  State<BoostLine> createState() => _BoostLineState();
}

class _BoostLineState extends State<BoostLine>
    with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!MediaQuery.of(context).disableAnimations && !_run.isAnimating) {
      _run.repeat();
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: AnimatedBuilder(
      animation: _run,
      builder: (context, child) {
        final t = _run.value;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 22),
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: SweepGradient(
              transform: GradientRotation(t * 6.283),
              colors: const [
                Color(0xFFFFD36A),
                Color(0xFFC084FC),
                Color(0xFFFFF1C1),
                Color(0xFF8B5CF6),
                Color(0xFFFFD36A),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: Color.lerp(
                  const Color(0x55F59E0B),
                  const Color(0x558B5CF6),
                  (t * 2 - 1).abs(),
                )!,
                blurRadius: 16,
              ),
            ],
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                begin: Alignment(-2 + t * 4, -1),
                end: Alignment(-1 + t * 4, 1),
                colors: const [
                  Color(0xFF24104D),
                  Color(0xFF4C1D95),
                  Color(0xFF24104D),
                ],
              ),
            ),
            child: child,
          ),
        );
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('🚀', style: TextStyle(fontSize: 18)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              systemText(context, widget.message),
              textAlign: TextAlign.center,
              style: context.text.labelLarge?.copyWith(
                color: const Color(0xFFFFE9A8),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A message from the team of the app, sent into every room from the dashboard: a gold card in the middle.
class TeamNotice extends StatelessWidget {
  const TeamNotice(this.message, {super.key});
  final Message message;
  @override
  Widget build(BuildContext context) {
    final value = asJson(message.system?['value']);
    final title = value['title'] as String?;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 20),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: BoxDecoration(
          gradient: SamarColors.gold,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(color: Color(0x55B98532), blurRadius: 14),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('📢', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 6),
                Text(
                  context.s('teamNotice'),
                  style: context.text.labelLarge?.copyWith(
                    color: Precious.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            if (title != null && title.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                title,
                textAlign: TextAlign.center,
                style: context.text.titleMedium?.copyWith(color: Precious.ink),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              value['text'] as String? ?? '',
              textAlign: TextAlign.center,
              style: context.text.bodyMedium?.copyWith(color: Precious.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// A translation under its message: a soft card with the language, the words, and a way to close it.
/// While it is on its way, three dots breathe in its place.
class TranslationCard extends StatelessWidget {
  const TranslationCard(
    this.note, {
    super.key,
    required this.body,
    required this.fg,
    required this.soft,
    required this.onClose,
  });
  final TranslationNote note;
  final TextStyle? body;
  final Color fg, soft;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final label = context.text.labelSmall?.copyWith(color: soft);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 8),
      decoration: BoxDecoration(
        color: fg.withAlpha(16),
        borderRadius: BorderRadius.circular(12),
        border: BorderDirectional(
          start: BorderSide(color: fg.withAlpha(90), width: 3),
        ),
      ),
      child: note.loading
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.translate_rounded, size: 14, color: soft),
                const SizedBox(width: 6),
                Text(context.s('translating'), style: label),
                const SizedBox(width: 6),
                _Dots(color: soft),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.translate_rounded, size: 14, color: soft),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '${context.s('translated')} · ${languageNames[note.to] ?? note.to}',
                        style: label,
                      ),
                    ),
                    InkWell(
                      onTap: onClose,
                      customBorder: const CircleBorder(),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 15, color: soft),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  note.text!,
                  style: body,
                  textDirection: directionOf(note.text!),
                ),
              ],
            ),
    );
  }
}

class _Dots extends StatefulWidget {
  const _Dots({required this.color});
  final Color color;
  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, __) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1.5),
            child: Opacity(
              opacity: 0.3 + 0.7 * ((((_c.value * 3) - i) % 3) < 1 ? 1 : 0),
              child: CircleAvatar(radius: 2.5, backgroundColor: widget.color),
            ),
          ),
      ],
    ),
  );
}

/// The moving shield a VIP bubble wears on its top corner.
class _Ornament extends StatelessWidget {
  const _Ornament({required this.art, required this.child});
  final String? art;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = art;
    if (a == null || a.isEmpty) return child;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          PositionedDirectional(
            top: -14,
            end: -8,
            child: IgnorePointer(child: ArtView(a, size: 28)),
          ),
        ],
      ),
    );
  }
}

/// A plain bubble, or a drawn one from the store (cloud, ticket, leaf…).
class _Skin extends StatelessWidget {
  const _Skin({
    required this.fancy,
    required this.mine,
    required this.decoration,
    required this.child,
  });
  final Json? fancy;
  final bool mine;
  final Decoration decoration;
  final Widget child;

  @override
  Widget build(BuildContext context) => fancy == null
      ? DecoratedBox(decoration: decoration, child: child)
      : FancyBubble(render: fancy!, mine: mine, child: child);
}

/// Which messages show as a photo stack: photos from one person, sent within a minute and a half of
/// each other, without a reply, not view-once. Key: index in [messages] (0 = newest). The newest
/// photo of a run holds the run (oldest first); the others hold an empty list and draw nothing.
Map<int, List<Message>> photoStacks(List<Message> messages) {
  bool photo(Message m) =>
      m.type == 'image' && !m.viewOnce && !m.deleted && m.replyTo == null;
  final out = <int, List<Message>>{};
  var i = 0;
  while (i < messages.length) {
    if (!photo(messages[i])) {
      i++;
      continue;
    }
    var j = i;
    while (j + 1 < messages.length &&
        j - i < 5 &&
        photo(messages[j + 1]) &&
        messages[j + 1].senderId == messages[i].senderId &&
        messages[j].createdAt
                .difference(messages[j + 1].createdAt)
                .inSeconds
                .abs() <=
            90 &&
        // Only the newest photo of a run may carry words.
        messages[j + 1].text.trim().isEmpty) {
      j++;
    }
    if (j > i) {
      out[i] = [for (var k = j; k >= i; k--) messages[k]];
      for (var k = i + 1; k <= j; k++) {
        out[k] = const [];
      }
    }
    i = j + 1;
  }
  return out;
}

/// Photos sent together: three cards fanned out like the mockup, the newest in front, with the
/// reactions of all of them under it. Each card opens its photo; a long press gives its own actions.
class PhotoStack extends ConsumerWidget {
  const PhotoStack(
    this.photos, {
    super.key,
    required this.mine,
    required this.room,
    required this.onActions,
    this.onToggle,
  });
  final List<Message> photos;
  final bool mine, room;
  final void Function(Message) onActions;
  final void Function(Message)? onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final progress = ref.read(outboxProvider.notifier).progress;
    final width = MediaQuery.sizeOf(context).width;
    final card = Size(width * .36, width * .46);
    final shown = photos.length > 3
        ? photos.sublist(photos.length - 3)
        : photos;
    final more = photos.length - shown.length;
    final last = photos.last;
    final sum = <String, int>{};
    for (final m in photos) {
      final counts = room
          ? m.counts
          : {for (final r in m.reactions) r.emoji: 1};
      counts.forEach((e, n) => sum[e] = (sum[e] ?? 0) + n);
    }
    // Back cards lean out to the sides; the newest stands straight in the middle.
    final places = shown.length == 2
        ? const [(-.16, -.10), (.16, .06)]
        : const [(-.30, -.14), (.30, .14), (0.0, 0.0)];
    Widget cardOf(Message m, (double, double) at) => Align(
      alignment: Alignment(at.$1 * 2.2, 0),
      child: Transform.rotate(
        angle: at.$2,
        child: GestureDetector(
          onTap: onToggle == null ? null : () => onToggle!(m),
          onLongPress: () => onActions(m),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .35),
                  blurRadius: 14,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Photo(m, progress, box: card),
          ),
        ),
      ),
    );
    final front = shown.length == 2 ? shown : [shown[0], shown[1], shown[2]];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (room && !mine && last.sender != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
              child: NameText.of(
                last.sender!,
                style: context.text.labelMedium?.copyWith(
                  color: c.ember ? c.accentText : null,
                ),
              ),
            ),
          SizedBox(
            width: width * .8,
            height: card.height + 24,
            child: Stack(
              alignment: Alignment.center,
              children: [
                for (final (k, m) in front.indexed) cardOf(m, places[k]),
                if (more > 0)
                  Positioned(
                    bottom: 18,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        context.s('morePhotos', {'n': context.number(more)}),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (sum.isNotEmpty)
            Wrap(
              spacing: 6,
              children: [
                for (final e in sum.entries)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.ember ? c.glass : c.raised,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: c.ink.withValues(alpha: .08)),
                    ),
                    child: Text('${e.key} ${context.number(e.value)}'),
                  ),
              ],
            ),
          if (last.text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                constraints: BoxConstraints(maxWidth: width * .74),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: mine ? c.mine : c.other ?? c.panel,
                  borderRadius: BorderRadius.circular(c.ember ? 22 : 14),
                ),
                child: Text(last.text, style: context.text.bodyLarge),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Text(
              context.time(last.createdAt),
              style: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
