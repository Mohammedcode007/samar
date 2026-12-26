import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'chat_state.dart';
import 'gifts.dart';
import 'more.dart';
import 'report_sheet.dart';
import 'unseen.dart';

/// Re-reads whenever a friendship or presence changes.
final onlineFriendsProvider = FutureProvider.autoDispose<List<UserCard>>((
  ref,
) async {
  listenLive(ref, (e) {
    if (e.name == 'friend:update') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  // People come and go without an event for friends outside the chat list.
  final timer = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  ref.watch(myIdProvider);
  return mapList(
    await cachedGet(ref, '/social/friends/online'),
    UserCard.fromJson,
  );
});

final requestsProvider = FutureProvider.autoDispose<List<UserCard>>((
  ref,
) async {
  listenLive(ref, (e) {
    if (e.name == 'friend:update') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  ref.watch(myIdProvider);
  final page = asJson(
    await cachedGet(ref, '/social/requests', query: {'limit': 50}),
  );
  return mapList(page['items'], UserCard.fromJson);
});

final suggestionsProvider =
    FutureProvider.autoDispose<List<({UserCard user, int mutual, Json json})>>((
      ref,
    ) async {
      ref.watch(myIdProvider);
      return mapList(
        await ref.read(apiProvider).get('/social/suggestions'),
        (j) => (
          user: UserCard.fromJson(asJson(j['user'])),
          mutual: j['mutual'] as int,
          json: j,
        ),
      );
    });

final profileProvider = FutureProvider.autoDispose.family<Profile, String>((
  ref,
  id,
) async {
  listenLive(ref, (e) {
    if (e.name == 'friend:update' && e.data['userId'] == id) {
      ref.invalidateSelf();
    }
  });
  return Profile.fromJson(asJson(await cachedGet(ref, '/users/$id')));
});

Future<void> openChatWith(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  await attempt(context, () async {
    final chat = Conversation.fromJson(
      asJson(await ref.read(apiProvider).post('/chats', {'userId': userId})),
    );
    if (context.mounted) context.push('/chats/${chat.id}');
  });
}

class RequestTile extends ConsumerWidget {
  const RequestTile(this.user, {super.key, this.onDone});
  final UserCard user;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiProvider);
    Future<void> done(Future<dynamic> call) async {
      await call;
      ref.invalidate(requestsProvider);
      onDone?.call();
    }

    return PersonTile(
      user,
      onTap: () => context.push('/users/${user.id}'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          BusyButton(
            compact: true,
            label: context.s('accept'),
            onPressed: () =>
                done(api.post('/social/friends/${user.id}/accept')),
          ),
          const SizedBox(width: 6),
          BusyButton(
            compact: true,
            primary: false,
            label: context.s('reject'),
            onPressed: () => done(api.delete('/social/friends/${user.id}')),
          ),
        ],
      ),
    );
  }
}

class PeopleScreen extends ConsumerWidget {
  const PeopleScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final waiting = ref.watch(requestsProvider).valueOrNull?.length ?? 0;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s('people')),
          actions: [
            IconButton(
              tooltip: s('findPeople'),
              icon: const Icon(Icons.person_search_outlined),
              onPressed: () => context.push('/find'),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: s('friends')),
              Tab(
                child: Badge(
                  isLabelVisible: waiting > 0,
                  label: Text(context.number(waiting)),
                  child: Text(s('requests')),
                ),
              ),
              Tab(text: s('sentRequests')),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            PagedList<UserCard>(
              // A new key re-reads the list after a friendship changes.
              key: ValueKey('friends$waiting'),
              path: '/social/users/${ref.watch(myIdProvider)}/friends',
              parse: UserCard.fromJson,
              empty: s('noFriends'),
              emptyAction: s('findPeople'),
              onEmptyAction: () => context.push('/find'),
              builder: (context, u, _) => PersonTile(
                u,
                onTap: () => context.push('/users/${u.id}'),
                trailing: IconButton(
                  tooltip: s('message'),
                  icon: const Icon(Icons.chat_bubble_outline),
                  onPressed: () => openChatWith(context, ref, u.id),
                ),
              ),
            ),
            PagedList<UserCard>(
              key: ValueKey('requests$waiting'),
              path: '/social/requests',
              parse: UserCard.fromJson,
              empty: s('noRequests'),
              builder: (context, u, remove) =>
                  RequestTile(u, key: ValueKey(u.id), onDone: remove),
            ),
            PagedList<UserCard>(
              path: '/social/requests',
              query: const {'box': 'outgoing'},
              parse: UserCard.fromJson,
              empty: s('noRequests'),
              builder: (context, u, remove) => PersonTile(
                u,
                onTap: () => context.push('/users/${u.id}'),
                trailing: BusyButton(
                  compact: true,
                  primary: false,
                  label: s('cancel'),
                  onPressed: () async {
                    await ref
                        .read(apiProvider)
                        .delete('/social/friends/${u.id}');
                    remove();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FindPeopleScreen extends StatefulWidget {
  const FindPeopleScreen({super.key});
  @override
  State<FindPeopleScreen> createState() => _FindPeopleScreenState();
}

class _FindPeopleScreenState extends State<FindPeopleScreen> {
  String _q = '';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: TextField(
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(hintText: context.s('searchHint')),
        onSubmitted: (v) => setState(() => _q = v.trim()),
      ),
    ),
    body: _q.isEmpty
        ? EmptyState(context.s('noSuggestions'))
        : PagedList<UserCard>(
            path: '/users/search',
            query: {'q': _q},
            parse: UserCard.fromJson,
            empty: context.s('noResults'),
            builder: (context, u, _) =>
                PersonTile(u, onTap: () => context.push('/users/${u.id}')),
          ),
  );
}

/// Followers, following, visitors and blocked people share one screen.
class PeopleListScreen extends ConsumerWidget {
  const PeopleListScreen(this.kind, {super.key, this.userId});
  final String kind;
  final String? userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final undo = kind == 'blocked' || kind == 'hiddenPeople';
    final path = switch (kind) {
      'visitors' => '/users/me/visitors',
      'blocked' => '/social/blocks',
      'hiddenPeople' => '/social/hidden',
      _ => '/social/users/$userId/$kind',
    };
    return Scaffold(
      appBar: AppBar(title: Text(s(kind))),
      body: PagedList<Json>(
        path: path,
        parse: (j) => j,
        empty: s(
          kind == 'visitors'
              ? 'noVisitors'
              : undo
              ? 'noBlocked'
              : 'noResults',
        ),
        builder: (context, j, remove) {
          final visit = kind == 'visitors';
          final u = UserCard.fromJson(visit ? asJson(j['user']) : j);
          return PersonTile(
            u,
            subtitle: visit
                ? context.when(DateTime.parse(j['lastAt'] as String).toLocal())
                : null,
            onTap: undo ? null : () => context.push('/users/${u.id}'),
            trailing: !undo
                ? null
                : BusyButton(
                    compact: true,
                    primary: false,
                    label: s(kind == 'blocked' ? 'unblock' : 'showAgain'),
                    onPressed: () async {
                      final unseen = ref.read(unseenProvider.notifier);
                      kind == 'blocked'
                          ? await unseen.block(u.id, false)
                          : await unseen.hide(u.id, false);
                      remove();
                    },
                  ),
          );
        },
      ),
    );
  }
}

/// The flag of a country from its two letters: the two regional letters together are drawn as the flag.
String flagOf(String? country) {
  if (country == null || !RegExp(r'^[A-Z]{2}$').hasMatch(country)) return '';
  return String.fromCharCodes(country.codeUnits.map((u) => 0x1F1E6 + u - 65));
}

/// Cover, portrait, name and numbers; shared by my page and everyone else's.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.name,
    required this.username,
    required this.publicId,
    this.avatarUrl,
    this.coverUrl,
    this.verified = false,
    this.lit = false,
    this.bio = '',
    this.place,
    this.country,
    this.stats,
    this.onStat,
    this.look,
  });

  final Look? look;

  final String name, username, publicId, bio;
  final String? avatarUrl, coverUrl, place, country;
  final bool verified, lit;
  final Json? stats;
  final void Function(String)? onStat;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final flag = flagOf(country);
    final level = look?.level;
    const coverHeight = 196.0, portrait = 112.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: coverHeight + portrait / 2,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // The cover fills the width and melts into the page.
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: coverHeight,
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, .62, 1],
                  ).createShader(r),
                  child: coverUrl != null
                      ? Image.network(
                          coverUrl!,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, __, ___) => const _PlainCover(),
                        )
                      : _PlainCover(look?.item('cover')),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    // A ring of light around the portrait; brighter while the person is online.
                    Container(
                      width: portrait + 14,
                      height: portrait + 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: SweepGradient(
                          colors: [
                            c.accent,
                            c.warm,
                            c.accent.withAlpha(120),
                            c.accent,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: c.accent.withAlpha(lit ? 120 : 50),
                            blurRadius: lit ? 26 : 14,
                          ),
                        ],
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: c.canvas, width: 4),
                        color: c.canvas,
                      ),
                      child: Avatar(
                        name: name,
                        url: avatarUrl,
                        size: portrait,
                        lit: lit,
                        frame: look?.item('frame'),
                      ),
                    ),
                    if (flag.isNotEmpty)
                      Positioned(
                        bottom: 2,
                        right: 2,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: c.canvas,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            flag,
                            style: const TextStyle(fontSize: 22, height: 1.1),
                          ),
                        ),
                      ),
                    if (level != null)
                      Positioned(bottom: -4, left: 6, child: _LevelChip(level)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: NameText(
                  look?.styledName ?? name,
                  look: look,
                  verified: verified,
                  style: context.text.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (flag.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(flag, style: const TextStyle(fontSize: 22)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              _Pill(
                '@$username',
                Icons.alternate_email,
                ltr: true,
                onTap: () => _copy(context, username),
              ),
              _Pill(
                'ID $publicId',
                Icons.tag,
                ltr: true,
                onTap: () => _copy(context, publicId),
              ),
              if (place != null) _Pill(place!, Icons.place_outlined),
            ],
          ),
        ),
        if (bio.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: c.raised,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: c.line),
              ),
              child: Text(
                bio,
                textAlign: TextAlign.center,
                style: context.text.bodyMedium?.copyWith(height: 1.5),
              ),
            ),
          ),
        if (stats != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  colors: [
                    c.raised,
                    Color.alphaBlend(c.accent.withAlpha(22), c.raised),
                  ],
                ),
                border: Border.all(color: c.line),
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    for (final (i, k) in [
                      'friends',
                      'followers',
                      'following',
                      'visits',
                    ].where((k) => stats![k] != null).indexed) ...[
                      if (i > 0)
                        VerticalDivider(
                          width: 1,
                          indent: 10,
                          endIndent: 10,
                          color: c.line,
                        ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: onStat == null || k == 'visits'
                              ? null
                              : () => onStat!(k),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Column(
                              children: [
                                Text(
                                  context.number(stats![k] as int),
                                  style: context.text.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  context.s(k),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Future<void> _copy(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) toast(context, context.s('profileCopied'));
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.label, this.icon, {this.ltr = false, this.onTap});
  final String label;
  final IconData icon;
  final bool ltr;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.raised,
      shape: StadiumBorder(side: BorderSide(color: c.line)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: c.dim),
              const SizedBox(width: 4),
              Text(
                label,
                textDirection: ltr ? TextDirection.ltr : null,
                style: context.text.labelMedium,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LevelChip extends StatelessWidget {
  const _LevelChip(this.level);
  final int level;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      gradient: const LinearGradient(
        colors: [Color(0xFF8B5CF6), Color(0xFFF59E0B)],
      ),
      border: Border.all(color: context.colors.canvas, width: 2),
    ),
    child: Text(
      'Lv $level',
      textDirection: TextDirection.ltr,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

/// Default cover: one soft tint, so a page without a photo still looks finished.
class _PlainCover extends StatelessWidget {
  const _PlainCover([this.render]);
  final Json? render;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient:
            gradientOf(render) ??
            LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [c.mine, c.raised],
            ),
      ),
      child: const Ambient(),
    );
  }
}

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final async = ref.watch(profileProvider(id));
    final p = async.valueOrNull;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(profileProvider(id)),
              )
            : loader,
      );
    }
    final r = p.relation;
    Future<void> act(Future<dynamic> call) async {
      await call;
      ref.invalidate(profileProvider(id));
      ref.invalidate(requestsProvider);
    }

    Future<void> menu() async {
      final hidden = ref.read(unseenProvider).hidden.contains(id);
      final pick = await choose<String>(context, [
        if (!r.blockedByMe)
          (
            value: 'follow',
            label: s(r.following ? 'unfollow' : 'follow'),
            icon: Icons.rss_feed,
          ),
        if (r.friend)
          (
            value: 'unfriend',
            label: s('unfriend'),
            icon: Icons.person_remove_outlined,
          ),
        (
          value: 'hide',
          label: s(hidden ? 'showMessages' : 'hideMessages'),
          icon: Icons.visibility_off_outlined,
        ),
        (value: 'report', label: s('report'), icon: Icons.flag_outlined),
        (
          value: 'block',
          label: s(r.blockedByMe ? 'unblock' : 'block'),
          icon: Icons.block,
        ),
      ]);
      if (pick == null || !context.mounted) return;
      switch (pick) {
        case 'follow':
          await attempt(
            context,
            () => act(
              r.following
                  ? api.delete('/social/follow/$id')
                  : api.put('/social/follow/$id'),
            ),
          );
        case 'unfriend':
          await attempt(context, () => act(api.delete('/social/friends/$id')));
        case 'hide':
          await attempt(
            context,
            () => ref.read(unseenProvider.notifier).hide(id, !hidden),
            done: s('done'),
          );
        case 'report':
          await showReport(context, targetType: 'user', targetId: id);
        case 'block':
          if (await toggleBlock(context, ref, id, blocked: r.blockedByMe)) {
            ref.invalidate(profileProvider(id));
            ref.invalidate(requestsProvider);
            ref.invalidate(chatsProvider);
          }
      }
    }

    final (label, action) = r.friend
        ? (null, null)
        : switch (r.request) {
            'sent' => (
              s('cancelRequest'),
              () => act(api.delete('/social/friends/$id')),
            ),
            'received' => (
              s('accept'),
              () => act(api.post('/social/friends/$id/accept')),
            ),
            _ => (s('addFriend'), () => act(api.post('/social/friends/$id'))),
          };
    final effect =
        p.user.look.item('profile_effect')?['effect'] as String? ??
        p.user.look.item('visit_effect')?['effect'] as String?;
    // A welcome drawn for VIP (falling stars, lights) plays instead of the built-in one.
    final effectArt =
        p.user.look.item('profile_effect')?['art'] as String? ??
        p.user.look.item('visit_effect')?['art'] as String?;
    final page = Scaffold(
      appBar: AppBar(
        actions: [
          if (!r.self && !p.limited)
            IconButton(
              tooltip: s('sendGift'),
              onPressed: () =>
                  showGifts(context, toId: id, toName: p.user.displayName),
              icon: Icon(Icons.card_giftcard, color: context.colors.warm),
            ),
          if (!r.self)
            IconButton(
              tooltip: MaterialLocalizations.of(context).showMenuTooltip,
              onPressed: menu,
              icon: const Icon(Icons.more_vert),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(profileProvider(id).future),
        child: ListView(
          children: [
            ProfileHeader(
              name: p.user.displayName,
              username: p.user.username,
              publicId: p.user.publicId,
              avatarUrl: p.user.avatarUrl,
              coverUrl: p.coverUrl,
              verified: p.user.verified,
              lit: p.user.online ?? false,
              look: p.user.look,
              bio: p.bio,
              place: placeText(context, p.city, p.country),
              country: p.country,
              stats: p.stats,
              onStat: (k) => context.push('/users/$id/$k'),
            ),
            ProfileHonors(
              rank: p.rank,
              crest: p.user.look.item('rank_badge')?['art'] as String?,
            ),
            if (!r.self && !r.blockedByMe)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    if (r.canMessage)
                      Expanded(
                        child: BusyButton(
                          label: s('message'),
                          onPressed: () => openChatWith(context, ref, id),
                        ),
                      ),
                    if (r.canMessage && label != null)
                      const SizedBox(width: 12),
                    if (label != null)
                      Expanded(
                        child: BusyButton(
                          label: label,
                          primary: !r.canMessage,
                          onPressed: action,
                        ),
                      ),
                  ],
                ),
              ),
            if (!p.limited) ProfileMore(p.user),
            if (p.limited)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: EmptyState(s('limited')),
              ),
            if (p.joinedAt != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  s('joined', {'date': context.date(p.joinedAt!)}),
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
    // The animation this person bought greets every visitor once, over the page.
    return effect == null
        ? page
        : Stack(
            children: [
              page,
              Positioned.fill(
                child: effectArt != null && effectArt.isNotEmpty
                    ? ArtOnce(effectArt, seconds: 6)
                    : FxOnce(effect, seconds: 6),
              ),
            ],
          );
  }
}

/// code → Arabic, English. Arab countries first, then common places of the diaspora.
const countries = <String, (String, String)>{
  'EG': ('مصر', 'Egypt'),
  'SA': ('السعودية', 'Saudi Arabia'),
  'AE': ('الإمارات', 'United Arab Emirates'),
  'KW': ('الكويت', 'Kuwait'),
  'QA': ('قطر', 'Qatar'),
  'BH': ('البحرين', 'Bahrain'),
  'OM': ('عُمان', 'Oman'),
  'JO': ('الأردن', 'Jordan'),
  'PS': ('فلسطين', 'Palestine'),
  'LB': ('لبنان', 'Lebanon'),
  'SY': ('سوريا', 'Syria'),
  'IQ': ('العراق', 'Iraq'),
  'YE': ('اليمن', 'Yemen'),
  'SD': ('السودان', 'Sudan'),
  'LY': ('ليبيا', 'Libya'),
  'TN': ('تونس', 'Tunisia'),
  'DZ': ('الجزائر', 'Algeria'),
  'MA': ('المغرب', 'Morocco'),
  'MR': ('موريتانيا', 'Mauritania'),
  'SO': ('الصومال', 'Somalia'),
  'DJ': ('جيبوتي', 'Djibouti'),
  'KM': ('جزر القمر', 'Comoros'),
  'TR': ('تركيا', 'Türkiye'),
  'DE': ('ألمانيا', 'Germany'),
  'FR': ('فرنسا', 'France'),
  'GB': ('بريطانيا', 'United Kingdom'),
  'IT': ('إيطاليا', 'Italy'),
  'SE': ('السويد', 'Sweden'),
  'NL': ('هولندا', 'Netherlands'),
  'US': ('الولايات المتحدة', 'United States'),
  'CA': ('كندا', 'Canada'),
  'AU': ('أستراليا', 'Australia'),
  'IR': ('إيران', 'Iran'),
  'PK': ('باكستان', 'Pakistan'),
  'IN': ('الهند', 'India'),
  'ID': ('إندونيسيا', 'Indonesia'),
  'MY': ('ماليزيا', 'Malaysia'),
  'NG': ('نيجيريا', 'Nigeria'),
  'ES': ('إسبانيا', 'Spain'),
  'BE': ('بلجيكا', 'Belgium'),
  'AT': ('النمسا', 'Austria'),
  'CH': ('سويسرا', 'Switzerland'),
  'NO': ('النرويج', 'Norway'),
  'DK': ('الدنمارك', 'Denmark'),
  'GR': ('اليونان', 'Greece'),
  'RU': ('روسيا', 'Russia'),
  'BR': ('البرازيل', 'Brazil'),
  'CN': ('الصين', 'China'),
  'JP': ('اليابان', 'Japan'),
};

String? placeText(BuildContext context, String? city, String? country) {
  final pair = countries[country];
  final parts = [
    if (city != null && city.isNotEmpty) city,
    if (pair != null) context.s.arabic ? pair.$1 : pair.$2,
  ];
  return parts.isEmpty ? null : parts.join(context.s.arabic ? '، ' : ', ');
}

/// What the team gave (a rank: merchant, admin, support…) and what was bought (a VIP crest),
/// side by side under the header: big moving crests with the name on a jewelled ribbon.
class ProfileHonors extends StatelessWidget {
  const ProfileHonors({super.key, this.rank, this.crest});
  final Json? rank;
  final String? crest;

  @override
  Widget build(BuildContext context) {
    final vip = crest != null && crest!.isNotEmpty ? crest : null;
    if (rank == null && vip == null) return const SizedBox.shrink();
    final both = rank != null && vip != null;
    final size = both ? 128.0 : 156.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (rank != null) Flexible(child: RankCrest(rank!, size: size)),
          if (both) const SizedBox(width: 10),
          if (vip != null)
            Flexible(
              child: Appear(
                from: 24,
                index: 1,
                child: ArtView(vip, size: size),
              ),
            ),
        ],
      ),
    );
  }
}

/// The team's rank: its crest, then its name on a ribbon in the rank's color, with a slow shine.
class RankCrest extends StatelessWidget {
  const RankCrest(this.rank, {super.key, this.size = 150});
  final Json rank;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final hex = (rank['color'] as String? ?? '#F5AD4B').replaceFirst('#', '');
    final tone = Color(int.tryParse('FF$hex', radix: 16) ?? 0xFFF5AD4B);
    final deep = Color.lerp(tone, Colors.black, .45)!;
    final art = (rank['animationUrl'] as String?)?.isNotEmpty == true
        ? rank['animationUrl'] as String
        : rank['imageUrl'] as String? ?? '';
    const gold = Color(0xFFF3C75A);
    return Appear(
      from: 24,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: size,
            child: art.isEmpty
                ? Icon(Icons.workspace_premium, color: tone, size: size * .6)
                : ArtView(art, size: size),
          ),
          Transform.translate(
            offset: Offset(0, -size * .08),
            child: Shine(
              every: 3200,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [deep, tone, deep]),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: gold, width: 1.6),
                  boxShadow: [
                    BoxShadow(
                      color: tone.withValues(alpha: .45),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.verified_rounded, size: 15, color: gold),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        localName(rank, s.arabic),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                          shadows: [
                            Shadow(color: Colors.black45, blurRadius: 4),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Text(
            s('rankOfficial'),
            style: context.text.labelSmall?.copyWith(color: tone),
          ),
        ],
      ),
    );
  }
}

/// A moving picture over the page for a few seconds, then it fades away.
class ArtOnce extends StatefulWidget {
  const ArtOnce(this.url, {super.key, this.seconds = 6});
  final String url;
  final double seconds;
  @override
  State<ArtOnce> createState() => _ArtOnceState();
}

class _ArtOnceState extends State<ArtOnce> {
  bool _shown = true, _gone = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer(Duration(milliseconds: (widget.seconds * 1000).round()), () {
      if (!mounted) return;
      setState(() => _shown = false);
      _t = Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _gone = true);
      });
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_gone || context.still) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 700),
        child: ArtView(widget.url, fit: BoxFit.cover),
      ),
    );
  }
}
