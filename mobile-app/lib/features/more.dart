import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../shared/widgets.dart';
import 'gifts.dart';
import 'spaces_screens.dart';
import 'store.dart';
import 'families.dart';
import 'stories.dart';
import 'together.dart';
import 'tweets.dart';

/// One search for people, rooms, my groups, posts and the store.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});
  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _input = TextEditingController();
  Future<dynamic>? _results;
  late Future<dynamic> _ideas = ref.read(apiProvider).get('/search/ideas');

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _search(String q) {
    if (q.trim().length < 2) return;
    _input.text = q.trim();
    setState(
      () => _results = ref
          .read(apiProvider)
          .get('/search', query: {'q': q.trim()}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _input,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: s('searchAll')),
          onSubmitted: _search,
        ),
      ),
      body: FutureBuilder<dynamic>(
        future: _results ?? _ideas,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) return loader;
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          final data = asJson(snap.data);
          if (_results == null) {
            return ListView(
              children: [
                for (final key in const ['recent', 'trending', 'suggested'])
                  if ((data[key] as List).isNotEmpty) ...[
                    Section(
                      s('ideas.$key'),
                      action: key == 'recent'
                          ? TextButton(
                              onPressed: () => attempt(context, () async {
                                await ref
                                    .read(apiProvider)
                                    .delete('/search/history');
                                if (mounted) {
                                  setState(
                                    () => _ideas = ref
                                        .read(apiProvider)
                                        .get('/search/ideas'),
                                  );
                                }
                              }),
                              child: Text(s('clear')),
                            )
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final q in data[key] as List)
                            ActionChip(
                              label: Text('$q'),
                              onPressed: () => _search('$q'),
                            ),
                        ],
                      ),
                    ),
                  ],
              ],
            );
          }
          final total = data.values.fold<int>(
            0,
            (n, v) => n + (v as List).length,
          );
          if (total == 0) return EmptyState(s('noResults'));
          return ListView(
            children: [
              if ((data['users'] as List).isNotEmpty) ...[
                Section(s('people')),
                for (final u in mapList(data['users'], UserCard.fromJson))
                  PersonTile(u, onTap: () => context.push('/users/${u.id}')),
              ],
              for (final kind in const ['room', 'group'])
                if ((data['${kind}s'] as List).isNotEmpty) ...[
                  Section(s('${kind}s')),
                  for (final j in mapList(data['${kind}s'], (j) => j))
                    SpaceTile(Space(kind, j)),
                ],
              if ((data['tweets'] as List).isNotEmpty) ...[
                Section(s('posts')),
                for (final t in mapList(data['tweets'], (j) => j)) TweetTile(t),
              ],
              if ((data['products'] as List).isNotEmpty) ...[
                Section(s('store')),
                for (final p in mapList(data['products'], (j) => j))
                  ListTile(
                    leading: SizedBox(
                      width: 60,
                      child: ProductPreview(p, size: 48),
                    ),
                    title: Text(localName(p, s.arabic)),
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => ProductSheet(p['id'] as String),
                    ),
                  ),
              ],
              for (final key in const ['badges', 'stickers'])
                if ((data[key] as List).isNotEmpty) ...[
                  Section(s(key)),
                  for (final b in mapList(data[key], (j) => j))
                    ListTile(
                      leading: Text(
                        b['icon'] as String? ?? '😀',
                        style: const TextStyle(fontSize: 24),
                      ),
                      title: Text(localName(b, s.arabic)),
                    ),
                ],
            ],
          );
        },
      ),
    );
  }
}

class ScheduledScreen extends ConsumerStatefulWidget {
  const ScheduledScreen({super.key});
  @override
  ConsumerState<ScheduledScreen> createState() => _ScheduledScreenState();
}

class _ScheduledScreenState extends ConsumerState<ScheduledScreen> {
  late Future<dynamic> _list = ref.read(apiProvider).get('/scheduled');

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('scheduledMessages'))),
      body: FutureBuilder<dynamic>(
        future: _list,
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          if (!snap.hasData) return loader;
          final list = mapList(snap.data, (j) => j);
          if (list.isEmpty) return EmptyState(s('noScheduled'));
          return ListView(
            children: [
              for (final m in list)
                ListTile(
                  title: Text(
                    m['text'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    m['status'] == 'failed'
                        ? s('scheduleFailed')
                        : '${context.day(DateTime.parse(m['sendAt'] as String).toLocal())} ${context.time(DateTime.parse(m['sendAt'] as String).toLocal())}',
                  ),
                  trailing: IconButton(
                    tooltip: s('cancel'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => attempt(context, () async {
                      await ref
                          .read(apiProvider)
                          .delete('/scheduled/${m['id']}');
                      if (mounted) {
                        setState(
                          () => _list = ref.read(apiProvider).get('/scheduled'),
                        );
                      }
                    }),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

final engagementProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async =>
      asJson(await ref.read(apiProvider).get('/engagement/users/$id')),
);
final giftGalleryProvider = FutureProvider.autoDispose
    .family<List<Json>, String>(
      (ref, id) async => mapList(
        await ref.read(apiProvider).get('/gifts/users/$id'),
        (j) => j,
      ),
    );
final highlightsProvider = FutureProvider.autoDispose
    .family<List<Json>, String>(
      (ref, id) async => mapList(
        await ref.read(apiProvider).get('/stories/highlights/$id'),
        (j) => j,
      ),
    );

/// Highlights, level, badges, gifts and posts: the lower half of every profile.
class ProfileMore extends ConsumerWidget {
  const ProfileMore(this.user, {super.key, this.mine = false});
  final UserCard user;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final e = ref.watch(engagementProvider(user.id)).valueOrNull;
    final gifts =
        ref.watch(giftGalleryProvider(user.id)).valueOrNull ?? const <Json>[];
    final highlights =
        ref.watch(highlightsProvider(user.id)).valueOrNull ?? const <Json>[];
    final badges = mapList(e?['badges'], (j) => j);
    final names = {for (final h in highlights) h['highlight'] as String};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (names.isNotEmpty)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final n in names)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ActionChip(
                      avatar: const Icon(Icons.star_border, size: 18),
                      label: Text(n),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => StoryViewer([
                            (
                              user: user,
                              allSeen: true,
                              muted: false,
                              stories: highlights
                                  .where((h) => h['highlight'] == n)
                                  .toList(),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ListTile(
          leading: const Icon(Icons.emoji_events_outlined),
          title: Text(
            s('level', {
              'n': context.number(e?['level'] as int? ?? user.look.level),
            }),
          ),
          subtitle: Text(
            s('points', {'n': context.number(e?['points'] as int? ?? 0)}),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/users/${user.id}/achievements'),
        ),
        if (user.look.family != null)
          ListTile(
            leading: FamilySign(user.look.family!, size: 34),
            title: Text(s('family')),
            subtitle: Text('[${user.look.family!['tag']}]'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/families/${user.look.family!['id']}'),
          ),
        BondsRow(user, mine: mine),
        if (badges.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final b in badges.where((b) => mine || b['shown'] == true))
                  InputChip(
                    avatar: '${b['emblem'] ?? ''}'.isEmpty
                        ? Text('${b['icon']}')
                        : Jewel(b, size: 24),
                    label: Text(localName(b, s.arabic)),
                    side: BorderSide(
                      color: rarityColor(b['rarity'] as String?),
                    ),
                    selected: mine && b['shown'] == true,
                    onPressed: !mine
                        ? null
                        : () => attempt(context, () async {
                            await ref.read(apiProvider).put(
                              '/engagement/badges/${b['id']}/shown',
                              {'shown': b['shown'] != true},
                            );
                            ref.invalidate(engagementProvider(user.id));
                            refreshMyLook(ref);
                          }),
                  ),
              ],
            ),
          ),
        if (gifts.isNotEmpty) ...[
          Section(s('giftsReceived')),
          SizedBox(
            height: 92,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final g in gifts)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                      children: [
                        GiftIcon(asJson(g['gift']), size: 48),
                        Text('×${context.number(g['count'] as int)}'),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        ListTile(
          leading: const Icon(Icons.article_outlined),
          title: Text(s('posts')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/users/${user.id}/posts'),
        ),
      ],
    );
  }
}

class AchievementsScreen extends ConsumerWidget {
  const AchievementsScreen(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final async = ref.watch(engagementProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(s('achievements'))),
      body: async.when(
        loading: () => loader,
        error: (e, _) => ErrorState(
          e,
          onRetry: () => ref.invalidate(engagementProvider(id)),
        ),
        data: (e) => ListView(
          children: [
            for (final a in mapList(e['achievements'], (j) => j))
              ListTile(
                leading: Opacity(
                  opacity: a['unlockedAt'] == null ? .4 : 1,
                  child: Text(
                    a['icon'] as String,
                    style: const TextStyle(fontSize: 28),
                  ),
                ),
                title: Text(localName(a, s.arabic)),
                subtitle: a['unlockedAt'] != null
                    ? Text(
                        context.day(
                          DateTime.parse(a['unlockedAt'] as String).toLocal(),
                        ),
                      )
                    : LinearProgressIndicator(
                        value: (a['progress'] as int) / (a['threshold'] as int),
                      ),
                trailing: Text(
                  '${context.number(a['progress'] as int)}/${context.number(a['threshold'] as int)}',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
