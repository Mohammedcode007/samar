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
    await ref.read(apiProvider).get('/social/friends/online'),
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
    await ref.read(apiProvider).get('/social/requests', query: {'limit': 50}),
  );
  return mapList(page['items'], UserCard.fromJson);
});

final suggestionsProvider =
    FutureProvider.autoDispose<List<({UserCard user, int mutual})>>((
      ref,
    ) async {
      ref.watch(myIdProvider);
      return mapList(
        await ref.read(apiProvider).get('/social/suggestions'),
        (j) => (
          user: UserCard.fromJson(asJson(j['user'])),
          mutual: j['mutual'] as int,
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
  return Profile.fromJson(
    asJson(await ref.read(apiProvider).get('/users/$id')),
  );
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
    this.stats,
    this.onStat,
    this.look,
  });

  final Look? look;

  final String name, username, publicId, bio;
  final String? avatarUrl, coverUrl, place;
  final bool verified, lit;
  final Json? stats;
  final void Function(String)? onStat;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 168,
          child: Stack(
            children: [
              Positioned.fill(
                bottom: 34,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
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
              ),
              PositionedDirectional(
                bottom: 0,
                start: 28,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c.canvas, width: 4),
                    color: c.canvas,
                  ),
                  child: Avatar(
                    name: name,
                    url: avatarUrl,
                    size: 92,
                    lit: lit,
                    frame: look?.item('frame'),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
          child: NameText(
            look?.styledName ?? name,
            look: look,
            verified: verified,
            style: context.text.headlineMedium,
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: publicId));
              if (context.mounted) toast(context, context.s('profileCopied'));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
              child: Text(
                '@$username · $publicId',
                textDirection: TextDirection.ltr,
                style: context.text.bodySmall,
              ),
            ),
          ),
        ),
        if (bio.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 4),
            child: Text(bio, style: context.text.bodyMedium),
          ),
        if (place != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Text(place!, style: context.text.bodySmall),
          ),
        if (stats != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                for (final k in ['friends', 'followers', 'following', 'visits'])
                  if (stats![k] != null)
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: onStat == null || k == 'visits'
                            ? null
                            : () => onStat!(k),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            children: [
                              Text(
                                context.number(stats![k] as int),
                                style: context.text.titleLarge,
                              ),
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
            ),
          ),
      ],
    );
  }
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
              stats: p.stats,
              onStat: (k) => context.push('/users/$id/$k'),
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
              Positioned.fill(child: FxOnce(effect, seconds: 6)),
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
};

String? placeText(BuildContext context, String? city, String? country) {
  final pair = countries[country];
  final parts = [
    if (city != null && city.isNotEmpty) city,
    if (pair != null) context.s.arabic ? pair.$1 : pair.$2,
  ];
  return parts.isEmpty ? null : parts.join(context.s.arabic ? '، ' : ', ');
}
