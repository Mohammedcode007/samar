import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/push.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'growth.dart';
import 'together.dart';
import 'luxury.dart';
import 'people.dart';
import 'stories.dart';
import 'tweets.dart';

final unreadNotificationsProvider = FutureProvider.autoDispose<int>((
  ref,
) async {
  listenLive(ref, (e) {
    if (e.name == 'notification:new') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  ref.watch(myIdProvider);
  final page = asJson(
    await ref.read(apiProvider).get('/notifications', query: {'limit': 1}),
  );
  return page['unread'] as int;
});

final announcementsProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) async =>
      mapList(await ref.read(apiProvider).get('/announcements'), (j) => j),
);
final homePostsProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  ref.watch(myIdProvider);
  final page = asJson(
    await ref
        .read(apiProvider)
        .get('/tweets/feed', query: {'kind': 'recommended', 'limit': 3}),
  );
  return mapList(page['items'], (j) => j);
});

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final me = ref.watch(meProvider);
    if (me == null) return const SizedBox.shrink();
    final online = ref.watch(onlineFriendsProvider);
    final requests =
        ref.watch(requestsProvider).valueOrNull ?? const <UserCard>[];
    final suggestions = ref.watch(suggestionsProvider);
    final unread = ref.watch(unreadNotificationsProvider).valueOrNull ?? 0;
    final announcements =
        ref.watch(announcementsProvider).valueOrNull ?? const <Json>[];
    final meets = ref.watch(meetsProvider('')).valueOrNull ?? const <Json>[];
    final on =
        ref.watch(featuresProvider).valueOrNull ?? const <String, dynamic>{};
    final posts = ref.watch(homePostsProvider).valueOrNull ?? const <Json>[];

    Future<void> refresh() async {
      ref.invalidate(requestsProvider);
      ref.invalidate(suggestionsProvider);
      ref.invalidate(storiesProvider);
      ref.invalidate(announcementsProvider);
      ref.invalidate(homePostsProvider);
      ref.invalidate(meetsProvider(''));
      ref.invalidate(growthProvider);
      ref.invalidate(unreadNotificationsProvider);
      await ref.refresh(onlineFriendsProvider.future);
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Logo(size: 30),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                s('hello', {'name': me.displayName}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: s('search'),
            icon: const Icon(Icons.search),
            onPressed: () => context.push('/search'),
          ),
          IconButton(
            tooltip: s('posts'),
            icon: const Icon(Icons.dynamic_feed_outlined),
            onPressed: () => context.push('/posts'),
          ),
          IconButton(
            tooltip: s('notifications'),
            onPressed: () => context.push('/notifications'),
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(context.number(unread)),
              child: const Icon(Icons.notifications_outlined),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          try {
            await refresh();
          } catch (_) {
            // Each section shows its own error.
          }
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const StoriesBar(),
            const DailyGift(hideWhenTaken: true),
            const LevelCard(),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  for (final (icon, label, route, show) in [
                    ('💌', 'invite', '/invite', on['invite'] != false),
                    ('🛡️', 'families', '/families', on['families'] != false),
                    ('🎙️', 'voiceMatch', '/match', on['match'] == true),
                    (
                      '🏆',
                      'bestPlayers',
                      '/game-leaders',
                      on['games'] != false,
                    ),
                    ('❔', 'help', '/help', true),
                  ])
                    if (show)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: ActionChip(
                          avatar: Text(icon),
                          label: Text(s(label)),
                          onPressed: () => context.push(route),
                        ),
                      ),
                ],
              ),
            ),
            if (meets.isNotEmpty) ...[
              Section(
                s('meets'),
                action: TextButton(
                  onPressed: () => context.push('/meets'),
                  child: Text(s('all')),
                ),
              ),
              Panel(children: [for (final m in meets.take(3)) MeetTile(m)]),
            ],
            for (final a in announcements)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                child: Material(
                  color: context.colors.mine,
                  borderRadius: BorderRadius.circular(18),
                  child: ListTile(
                    leading: Icon(
                      Icons.campaign_outlined,
                      color: context.colors.accentText,
                    ),
                    title: Text(localName(a, s.arabic, 'title')),
                    subtitle: localName(a, s.arabic, 'body').isEmpty
                        ? null
                        : Text(localName(a, s.arabic, 'body')),
                    onTap: (a['link'] as String? ?? '').startsWith('https://')
                        ? () => openLink(context, a['link'] as String)
                        : null,
                  ),
                ),
              ),
            Section(s('awake')),
            SizedBox(
              height:
                  78.0 *
                  MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.4),
              child: online.when(
                skipLoadingOnRefresh: true,
                loading: () => loader,
                error: (e, _) => Center(child: Text(errorText(context, e))),
                data: (list) => list.isEmpty
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            s('noneAwake'),
                            style: context.text.bodyMedium?.copyWith(
                              color: context.colors.dim,
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (context, i) => InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => openChatWith(context, ref, list[i].id),
                          child: SizedBox(
                            width: 54,
                            child: Column(
                              children: [
                                Avatar.of(list[i], size: 46),
                                const SizedBox(height: 4),
                                Text(
                                  list[i].displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.text.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            if (!me.hasRecoveryCode)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: Material(
                  color: context.colors.panel,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s('saveCode'), style: context.text.titleMedium),
                        const SizedBox(height: 4),
                        Text(s('saveCodeBody'), style: context.text.bodySmall),
                        const SizedBox(height: 10),
                        FilledButton(
                          onPressed: () => context.push('/security'),
                          child: Text(s('createCode')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (requests.isNotEmpty) ...[
              Section(s('requests')),
              Panel(
                children: [
                  for (final u in requests.take(3))
                    RequestTile(u, key: ValueKey(u.id)),
                ],
              ),
            ],
            Section(
              s('posts'),
              action: TextButton(
                onPressed: () => context.push('/posts'),
                child: Text(s('all')),
              ),
            ),
            if (posts.isEmpty)
              EmptyState(s('noPosts'))
            else
              for (final t in posts) TweetTile(t, key: ValueKey(t['id'])),
            Section(s('suggestions')),
            ...suggestions.when(
              skipLoadingOnRefresh: true,
              loading: () => [loader],
              error: (e, _) => [
                ErrorState(
                  e,
                  onRetry: () => ref.invalidate(suggestionsProvider),
                ),
              ],
              data: (list) => list.isEmpty
                  ? [
                      EmptyState(
                        s('noSuggestions'),
                        action: s('findPeople'),
                        onAction: () => context.push('/find'),
                      ),
                    ]
                  : [
                      Panel(
                        children: [
                          for (final x in list)
                            PersonTile(
                              x.user,
                              key: ValueKey(x.user.id),
                              subtitle: x.mutual == 0
                                  ? null
                                  : s('mutual', {
                                      'n': context.number(x.mutual),
                                    }),
                              onTap: () => context.push('/users/${x.user.id}'),
                              trailing: BusyButton(
                                compact: true,
                                primary: false,
                                label: s('addFriend'),
                                onPressed: () async {
                                  await ref
                                      .read(apiProvider)
                                      .post('/social/friends/${x.user.id}');
                                  ref.invalidate(suggestionsProvider);
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }
}

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: Text(context.s('notifications')),
      actions: [
        IconButton(
          tooltip: context.s('privacy'),
          icon: const Icon(Icons.tune),
          onPressed: () => context.push('/notification-settings'),
        ),
      ],
    ),
    body: PagedList<Json>(
      path: '/notifications',
      parse: (j) => j,
      empty: context.s('noNotifications'),
      onLoaded: () {
        // The screen may be closed before the answer, so do not hold its ref.
        final container = ProviderScope.containerOf(context, listen: false);
        ref
            .read(apiProvider)
            .post('/notifications/read')
            .then(
              (_) => container.invalidate(unreadNotificationsProvider),
              onError: (_) {},
            );
      },
      builder: (context, n, _) {
        final actor = n['actor'] == null
            ? null
            : UserCard.fromJson(asJson(n['actor']));
        final data = asJson(n['data']);
        final key = 'n.${data['event'] ?? n['kind']}';
        final place = data['name'] as String?;
        final route = data['route'];
        return ListTile(
          tileColor: n['read'] == true
              ? null
              : context.colors.mine.withAlpha(110),
          leading: actor != null
              ? Avatar.of(actor, size: 42)
              : CircleAvatar(
                  radius: 21,
                  backgroundColor: context.colors.raised,
                  child: Icon(
                    n['kind'] == 'security'
                        ? Icons.shield_outlined
                        : data['event'] == 'broadcast'
                        ? Icons.campaign_outlined
                        : Icons.notifications_outlined,
                    color: context.colors.accentText,
                  ),
                ),
          title: Text(
            [
              if (actor != null) actor.displayName,
              // A newer server may send an event this version has no words for.
              context.s(context.s.has(key) ? key : 'notifications'),
              if (place != null) '($place)',
              if (data['event'] == 'broadcast' && data['title'] is String)
                '— ${data['title']}',
            ].join(' '),
          ),
          subtitle: Text(
            [
              if (data['event'] == 'broadcast' && data['body'] is String)
                data['body'] as String,
              context.when(DateTime.parse(n['createdAt'] as String).toLocal()),
            ].join('\n'),
          ),
          onTap: () => isOwnRoute(route)
              ? context.push(route as String)
              : n['kind'] == 'security'
              ? context.push('/security')
              : actor == null || actor.deleted
              ? null
              : context.push('/users/${actor.id}'),
        );
      },
    ),
  );
}
