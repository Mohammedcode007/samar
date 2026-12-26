import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/calls.dart';
import 'theme.dart';
import '../features/chat_screen.dart';
import '../features/chat_state.dart';
import '../features/earnings.dart';
import '../features/families.dart';
import '../features/growth.dart';
import '../features/help.dart';
import '../features/invite.dart';
import '../features/match.dart';
import '../features/together.dart';
import '../games/game_panel.dart';
import '../features/chats_screen.dart';
import '../features/locked_chats.dart';
import '../features/arena_screen.dart';
import '../features/guard.dart';
import '../features/home_screen.dart';
import '../features/leaving.dart';
import '../features/invite_card.dart';
import '../features/look_settings.dart';
import '../features/me_screen.dart';
import '../features/backup.dart';
import '../features/luxury.dart';
import '../features/more.dart';
import '../features/people.dart';
import '../features/space_screen.dart';
import '../features/spaces_screens.dart';
import '../features/spaces_state.dart';
import '../features/store.dart';
import '../features/stories.dart';
import '../features/support.dart';
import '../features/team.dart';
import '../features/tweets.dart';
import '../features/welcome_screen.dart';
import 'models.dart';
import '../features/country_gate.dart';
import 'push.dart';
import 'session.dart';
import 'settings.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final changed = ValueNotifier(0);
  ref.listen(sessionProvider, (_, __) => changed.value++);
  GoRoute page(String path, Widget Function(GoRouterState) build) =>
      GoRoute(path: path, builder: (_, state) => build(state));
  StatefulShellBranch tab(String path, Widget screen) => StatefulShellBranch(
    routes: [GoRoute(path: path, builder: (_, __) => screen)],
  );

  final router = GoRouter(
    initialLocation: '/home',
    refreshListenable: changed,
    redirect: (_, state) {
      final session = ref.read(sessionProvider);
      final at = state.matchedLocation;
      final outside = at == '/welcome' || at == '/recover';
      return switch (session) {
        SessionLoading() => at == '/splash' ? null : '/splash',
        SignedOut() => outside ? null : '/welcome',
        // A country comes first: it shows as a flag on the profile, and finds people nearby.
        SignedIn(:final me) when me.country == null =>
          at == '/country' ? null : '/country',
        SignedIn() =>
          outside || at == '/splash' || at == '/country' ? '/home' : null,
      };
    },
    routes: [
      page('/splash', (_) => const SplashScreen()),
      page('/welcome', (_) => const WelcomeScreen()),
      page('/recover', (_) => const RecoverScreen()),
      page('/password', (_) => const PasswordScreen()),
      page('/country', (_) => const CountryScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, __, shell) => _Shell(shell),
        branches: [
          tab('/home', const HomeScreen()),
          tab('/chats', const ChatsScreen()),
          tab('/rooms', const RoomsScreen()),
          tab('/groups', const GroupsScreen()),
          tab('/store', const StoreScreen()),
          tab('/me', const MeScreen()),
        ],
      ),
      page('/chats/:id', (s) {
        final id = s.pathParameters['id']!;
        return ChatScreen(id, key: ValueKey(id));
      }),
      page('/users/:id', (s) => ProfileScreen(s.pathParameters['id']!)),
      page(
        '/calls/:id',
        (s) => CallScreen(
          s.pathParameters['id']!,
          key: ValueKey(s.pathParameters['id']),
          ticket: s.extra is Map ? asJson(s.extra) : null,
        ),
      ),
      for (final kind in ['room', 'group']) ...[
        page('/create/$kind', (_) => SpaceForm(kind)),
        page('/${kind}s/:id', (s) {
          final id = s.pathParameters['id']!;
          return SpaceScreen(kind, id, key: ValueKey(id));
        }),
        page(
          '/${kind}s/:id/info',
          (s) => SpaceInfoScreen(kind, s.pathParameters['id']!),
        ),
        page(
          '/${kind}s/:id/members',
          (s) => SpaceMembersScreen(
            kind,
            s.pathParameters['id']!,
            list: s.uri.queryParameters['list'],
          ),
        ),
        if (kind == 'room')
          page(
            '/rooms/:id/creator',
            (s) => CreatorToolsScreen(s.pathParameters['id']!),
          ),
        page(
          '/${kind}s/:id/edit',
          (s) => s.extra is Space
              ? SpaceForm(kind, space: s.extra! as Space)
              : SpaceInfoScreen(kind, s.pathParameters['id']!),
        ),
        page(
          '/${kind}s/:id/guard',
          (s) => GuardScreen('/${kind}s/${s.pathParameters['id']}'),
        ),
        page(
          '/${kind}s/:id/log',
          (s) => SpaceLogScreen('/${kind}s/${s.pathParameters['id']}'),
        ),
      ],
      // Boost exists for public rooms only; events for private groups only.
      page(
        '/rooms/:id/game/:game',
        (s) => GameScreen(s.pathParameters['id']!, s.pathParameters['game']!),
      ),
      page(
        '/rooms/:id/challenge',
        (s) => ChallengeScreen(s.pathParameters['id']!),
      ),
      page(
        '/rooms/:id/meets',
        (s) => MeetsScreen(
          roomId: s.pathParameters['id']!,
          mayAdd: s.uri.queryParameters['add'] == '1',
        ),
      ),
      page(
        '/game-leaders',
        (s) => GameLeadersScreen(roomId: s.uri.queryParameters['room']),
      ),
      page('/growth', (_) => const GrowthScreen()),
      page('/invite', (_) => const InviteScreen()),
      page('/families', (_) => const FamiliesScreen()),
      page('/families/:id', (s) => FamilyScreen(s.pathParameters['id']!)),
      page(
        '/new-family',
        (s) => FamilyForm(family: s.extra is Json ? s.extra! as Json : null),
      ),
      page('/bonds', (_) => const BondsScreen()),
      page('/meets', (_) => const MeetsScreen()),
      page('/match', (_) => const MatchScreen()),
      page('/earnings', (_) => const EarningsScreen()),
      page(
        '/help',
        (s) => HelpScreen(section: s.uri.queryParameters['section']),
      ),
      page('/rooms/:id/boost', (s) => BoostScreen(s.pathParameters['id']!)),
      page(
        '/groups/:id/events',
        (s) => GroupEventsScreen(s.pathParameters['id']!),
      ),
      for (final kind in ['chats', 'rooms', 'groups'])
        page(
          '/shared/$kind/:id',
          (s) => SharedMediaScreen('/$kind/${s.pathParameters['id']}'),
        ),
      page(
        '/store/products',
        (s) => ProductsScreen(category: s.uri.queryParameters['category']),
      ),
      page('/store/wishlist', (_) => const ProductsScreen(wishlist: true)),
      page(
        '/inventory',
        (s) => InventoryScreen(chatId: s.uri.queryParameters['chat']),
      ),
      page('/wallet', (_) => const WalletScreen()),
      page('/purchases', (_) => const PurchasesScreen()),
      page('/vip', (_) => const VipScreen()),
      page('/new-story', (_) => const NewStoryScreen()),
      page('/story-archive', (_) => const StoryArchiveScreen()),
      page('/close-friends', (_) => const CloseFriendsScreen()),
      page('/posts', (_) => const FeedScreen()),
      page(
        '/hashtag/:tag',
        (s) => FeedScreen(hashtag: s.pathParameters['tag']),
      ),
      page(
        '/users/:id/posts',
        (s) => FeedScreen(userId: s.pathParameters['id']),
      ),
      page(
        '/new-tweet',
        (s) => NewTweetScreen(quote: s.uri.queryParameters['quote']),
      ),
      page('/tweets/:id', (s) => TweetScreen(s.pathParameters['id']!)),
      page('/support', (_) => const SupportScreen()),
      page('/new-ticket', (_) => const NewTicketScreen()),
      page('/support/:id', (s) => TicketScreen(s.pathParameters['id']!)),
      page('/search', (_) => const SearchScreen()),
      page('/scheduled', (_) => const ScheduledScreen()),
      page(
        '/leaderboard',
        (s) => TopScreen(roomId: s.uri.queryParameters['room']),
      ),
      page('/entry-message', (_) => const EntryMessageScreen()),
      page('/team', (_) => const TeamScreen()),
      page('/team/support', (_) => const TeamInboxScreen()),
      page(
        '/team/support/:id',
        (s) => TeamTicketScreen(s.pathParameters['id']!),
      ),
      page('/team/users', (_) => const TeamUsersScreen()),
      page('/team/users/:id', (s) => TeamUserScreen(s.pathParameters['id']!)),
      page('/team/reports', (_) => const TeamReportsScreen()),
      page(
        '/users/:id/achievements',
        (s) => AchievementsScreen(s.pathParameters['id']!),
      ),
      page('/people', (_) => const PeopleScreen()),
      for (final kind in ['friends', 'followers', 'following'])
        page(
          '/users/:id/$kind',
          (s) => PeopleListScreen(kind, userId: s.pathParameters['id']),
        ),
      page('/find', (_) => const FindPeopleScreen()),
      page('/archived', (_) => const ArchivedScreen()),
      page('/locked-chats', (_) => const LockedChatsScreen()),
      page('/arena', (_) => const ArenaScreen()),
      page(
        '/search-messages',
        (s) =>
            SearchMessagesScreen(conversationId: s.uri.queryParameters['in']),
      ),
      page('/notifications', (_) => const NotificationsScreen()),
      page('/visitors', (_) => const PeopleListScreen('visitors')),
      page('/blocked', (_) => const PeopleListScreen('blocked')),
      page('/settings/text-size', (_) => const TextSizeScreen()),
      page('/settings/translate', (_) => const TranslateScreen()),
      page('/settings/name-mark', (_) => const NameMarkScreen()),
      page('/hidden-people', (_) => const PeopleListScreen('hiddenPeople')),
      page('/edit-profile', (_) => const EditProfileScreen()),
      page('/privacy', (_) => const PrivacyScreen()),
      page('/invite-blocks', (_) => const InviteBlocksScreen()),
      page('/security', (_) => const SecurityScreen()),
      page('/e2e', (_) => const BackupScreen()),
      page('/notification-settings', (_) => const NotificationSettingsScreen()),
    ],
  );
  final sub = pushRoutes.stream.listen((route) => router.push(route));
  ref.onDispose(() {
    sub.cancel();
    router.dispose();
    changed.dispose();
  });
  return router;
});

class _Shell extends ConsumerWidget {
  const _Shell(this.shell);
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    // Keeps the outbox alive: messages from the last run go out without opening their chat.
    ref.listen(outboxProvider, (_, __) {});
    ref.listen(streaksProvider, (_, __) {});
    final unread = ref.watch(unreadProvider);
    final requests = ref.watch(requestsProvider).valueOrNull?.length ?? 0;
    final groups = ref.watch(groupUnreadProvider);
    Widget counted(int n, IconData icon) => Badge(
      isLabelVisible: n > 0,
      label: Text(context.number(n)),
      child: Icon(icon),
    );
    return StayAlive(
      atHome: shell.currentIndex == 0,
      goHome: () => shell.goBranch(0),
      child: Scaffold(
        body: shell,
        // The new design: a floating pill of tabs, as in the chats mockup. Same tabs, same badges.
        bottomNavigationBar: context.colors.ember
            ? _PillBar(
                index: shell.currentIndex,
                onTap: (i) =>
                    shell.goBranch(i, initialLocation: i == shell.currentIndex),
                items: [
                  (Icons.home_outlined, Icons.home_rounded, s('home'), 0),
                  (
                    Icons.chat_bubble_outline_rounded,
                    Icons.chat_bubble_rounded,
                    s('chats'),
                    unread,
                  ),
                  (Icons.forum_outlined, Icons.forum_rounded, s('rooms'), 0),
                  (
                    Icons.groups_outlined,
                    Icons.groups_rounded,
                    s('groups'),
                    groups,
                  ),
                  (
                    Icons.storefront_outlined,
                    Icons.storefront_rounded,
                    s('store'),
                    0,
                  ),
                  (
                    Icons.person_outline_rounded,
                    Icons.person_rounded,
                    s('me'),
                    requests,
                  ),
                ],
              )
            : NavigationBar(
                selectedIndex: shell.currentIndex,
                onDestinationSelected: (i) =>
                    shell.goBranch(i, initialLocation: i == shell.currentIndex),
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.home_outlined),
                    selectedIcon: const Icon(Icons.home),
                    label: s('home'),
                  ),
                  NavigationDestination(
                    icon: counted(unread, Icons.chat_bubble_outline),
                    selectedIcon: counted(unread, Icons.chat_bubble),
                    label: s('chats'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.forum_outlined),
                    selectedIcon: const Icon(Icons.forum),
                    label: s('rooms'),
                  ),
                  NavigationDestination(
                    icon: counted(groups, Icons.groups_outlined),
                    selectedIcon: counted(groups, Icons.groups),
                    label: s('groups'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.storefront_outlined),
                    selectedIcon: const Icon(Icons.storefront),
                    label: s('store'),
                  ),
                  NavigationDestination(
                    icon: counted(requests, Icons.person_outline),
                    selectedIcon: counted(requests, Icons.person),
                    label: s('me'),
                  ),
                ],
              ),
      ),
    );
  }
}

class _PillBar extends StatelessWidget {
  const _PillBar({
    required this.index,
    required this.onTap,
    required this.items,
  });
  final int index;
  final void Function(int) onTap;
  final List<(IconData, IconData, String, int)> items;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.lerp(c.panel, c.canvas, .25)!.withValues(alpha: .96),
            borderRadius: BorderRadius.circular(36),
            border: Border.all(color: c.ink.withValues(alpha: .08)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .35),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                for (final (i, (off, on, label, count)) in items.indexed)
                  Expanded(
                    child: _PillItem(
                      icon: i == index ? on : off,
                      label: label,
                      count: count,
                      selected: i == index,
                      onTap: () => onTap(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PillItem extends StatelessWidget {
  const _PillItem({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tone = selected ? c.ink : c.dim;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? c.raised : Colors.transparent,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Badge(
                isLabelVisible: count > 0,
                label: Text(context.number(count)),
                child: Icon(icon, size: 22, color: tone),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: tone,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
