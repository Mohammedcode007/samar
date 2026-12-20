import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../games/boards.dart';
import '../shared/widgets.dart';
import 'gifts.dart';

/// What the team switched on for everyone: games, invitations, families and the rest.
final featuresProvider = FutureProvider<Json>((ref) async {
  listenLive(ref, (_) {}, onReconnect: ref.invalidateSelf);
  return asJson(asJson(await ref.read(apiProvider).get('/config'))['features']);
});

final growthProvider = FutureProvider.autoDispose<Json>((ref) async {
  ref.watch(myIdProvider);
  listenLive(ref, (e) {
    if (e.name == 'level:up' || e.name == 'growth:open') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  return asJson(await ref.read(apiProvider).get('/growth'));
});

/// Days in a row with each person: user id → count, and whether both wrote today.
typedef Streak = ({int count, bool done});

class StreaksController extends Notifier<Map<String, Streak>> {
  @override
  Map<String, Streak> build() {
    if (ref.watch(myIdProvider).isEmpty) return const {};
    listenLive(ref, (e) {
      if (e.name == 'streak:update') {
        state = {
          ...state,
          e.data['userId'] as String: (
            count: e.data['count'] as int,
            done: true,
          ),
        };
      }
    }, onReconnect: _load);
    Future.microtask(_load);
    return const {};
  }

  Future<void> _load() async {
    try {
      final rows = await ref.read(apiProvider).get('/growth/streaks');
      state = {
        for (final r in mapList(rows, (r) => r))
          r['userId'] as String: (
            count: r['count'] as int,
            done: r['done'] as bool,
          ),
      };
    } on ApiException {
      // Asked again with the next connection.
    }
  }
}

final streaksProvider =
    NotifierProvider<StreaksController, Map<String, Streak>>(
      StreaksController.new,
    );

/// A small flame next to a name. It is grey until both wrote today.
class StreakMark extends ConsumerWidget {
  const StreakMark(this.userId, {super.key});
  final String userId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final streak = ref.watch(streaksProvider)[userId];
    if (streak == null || streak.count < 2) return const SizedBox.shrink();
    return Tooltip(
      message: context.s('streakDays', {'n': context.number(streak.count)}),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 4),
          FxPaint(
            (c, box, t) => paintStreak(
              c,
              box.width / 2,
              box.height / 2 + 1,
              7,
              streak.count,
              t,
              asleep: !streak.done,
            ),
            moving: false,
            poster: .3,
            size: const Size.square(18),
          ),
          Text(context.number(streak.count), style: context.text.labelSmall),
        ],
      ),
    );
  }
}

/// Celebrates over any screen: a new level, and the first opening of a day.
class GrowthNews extends ConsumerStatefulWidget {
  const GrowthNews({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<GrowthNews> createState() => _GrowthNewsState();
}

class _GrowthNewsState extends ConsumerState<GrowthNews> {
  StreamSubscription<ServerEvent>? _sub;
  Timer? _hide;
  Json? _level, _day;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(socketProvider).events.listen((e) {
      if (!mounted) return;
      if (e.name == 'level:up') _show(level: e.data);
      if (e.name == 'growth:open') _show(day: e.data);
    });
  }

  void _show({Json? level, Json? day}) {
    // A new level is worth more than the greeting of the day.
    if (day != null && _level != null) return;
    setState(() {
      _level = level;
      _day = day;
    });
    _hide?.cancel();
    _hide = Timer(Duration(seconds: level != null ? 6 : 4), () {
      if (mounted) {
        setState(() {
          _level = null;
          _day = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (_day != null)
        Positioned(
          top: MediaQuery.paddingOf(context).top + 8,
          left: 16,
          right: 16,
          child: IgnorePointer(
            child: Appear(from: -40, child: _DayCard(_day!)),
          ),
        ),
      if (_level != null)
        Positioned.fill(
          child: GestureDetector(
            onTap: () => setState(() => _level = null),
            child: _LevelUp(_level!),
          ),
        ),
    ],
  );
}

class _DayCard extends StatelessWidget {
  const _DayCard(this.day);
  final Json day;
  @override
  Widget build(BuildContext context) {
    final days = day['days'] as int;
    return Precious(
      radius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          FxPaint(
            (c, box, t) =>
                paintStreak(c, box.width / 2, box.height / 2, 15, days, t),
            size: const Size.square(38),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.s('dayOpened', {
                'n': context.number(days),
                'points': context.number(day['points'] as int),
              }),
              style: context.text.titleMedium?.copyWith(color: Precious.light),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelUp extends StatelessWidget {
  const _LevelUp(this.level);
  final Json level;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final reward = level['reward'] == null ? null : asJson(level['reward']);
    final coins = level['coins'] as int;
    return Material(
      color: const Color(0xB8080B14),
      child: Stack(
        alignment: Alignment.center,
        children: [
          const Positioned.fill(child: FxOnce('fireworks', seconds: 6)),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: Duration(milliseconds: context.still ? 0 : 900),
            curve: Curves.elasticOut,
            builder: (_, v, child) =>
                Transform.scale(scale: math.max(0, v), child: child),
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: Precious(
                padding: const EdgeInsets.all(26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LevelMedal(level['level'] as int, size: 116),
                    const SizedBox(height: 14),
                    Text(
                      s('newLevel'),
                      style: context.text.headlineMedium?.copyWith(
                        color: Precious.light,
                      ),
                    ),
                    if (reward != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(localName(reward, s.arabic)),
                      ),
                    if (coins > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: CoinText(
                          coins,
                          style: context.text.titleLarge?.copyWith(
                            color: Precious.light,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The level in a medal. Its metal changes as the level grows.
class LevelMedal extends StatelessWidget {
  const LevelMedal(this.level, {super.key, this.size = 64});
  final int level;
  final double size;
  static List<int> colors(int level) => level >= 50
      ? const [0xF8DE9A, 0xD8365F]
      : level >= 30
      ? const [0xF8DE9A, 0x7A5BD0]
      : level >= 20
      ? const [0xF0C75E, 0x2F8F5B]
      : level >= 10
      ? const [0xF0C75E, 0x33457F]
      : level >= 5
      ? const [0xD5DCE8, 0x4E79C9]
      : const [0xC98B5A, 0x6B3F1D];
  @override
  Widget build(BuildContext context) {
    final [metal, jewel] = colors(level);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          FxPaint((c, box, t) {
            final m = box.width / 2, r = box.width * .4;
            c.glow(m, m, r * 1.25, r * 1.25, metal, .35);
            c.ring(
              m,
              m,
              r,
              r * .2,
              [
                metal, 0xFFFFFF, metal, mixRgb(metal, 0x2A1A05, .5), metal, //
              ],
              t,
              1,
            );
            c.dot(m, m, r * .88, mixRgb(jewel, 0x0A0C18, .35), 1);
            c.dot(m, m - r * .04, r * .8, jewel, 1);
            c.glow(m - r * .25, m - r * .35, r * .55, r * .4, 0xFFFFFF, .45);
          }, size: Size.square(size)),
          Text(
            context.number(level),
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: size * .3,
              height: 1.1,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.value);
  final double value;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
    duration: Duration(milliseconds: context.still ? 0 : 800),
    curve: Curves.easeOutCubic,
    builder: (_, v, __) => ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: LinearProgressIndicator(
        value: v,
        minHeight: 8,
        color: context.colors.warm,
        backgroundColor: context.colors.line,
      ),
    ),
  );
}

/// The level at a glance, for the home page and the profile.
class LevelCard extends ConsumerWidget {
  const LevelCard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final g = ref.watch(growthProvider).valueOrNull;
    if (g == null) return const SizedBox.shrink();
    final from = g['from'] as int, to = g['to'] as int;
    final ready =
        mapList(
          g['missions'],
          (m) => m,
        ).where((m) => m['ready'] == true).length +
        mapList(
          g['season'] == null ? null : asJson(g['season'])['rewards'],
          (r) => r,
        ).where((r) => r['ready'] == true).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      child: Precious(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => context.push('/growth'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                LevelMedal(g['level'] as int, size: 52),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s('myLevel'),
                        style: context.text.titleMedium?.copyWith(
                          color: Precious.light,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _Bar(((g['points'] as int) - from) / (to - from)),
                      const SizedBox(height: 4),
                      Text(
                        s('pointsToNext', {
                          'n': context.number(to - (g['points'] as int)),
                        }),
                        style: context.text.labelSmall?.copyWith(
                          color: Precious.light,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (ready > 0)
                  Badge(
                    label: Text(context.number(ready)),
                    child: const Icon(Icons.card_giftcard),
                  )
                else
                  const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GrowthScreen extends ConsumerWidget {
  const GrowthScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final async = ref.watch(growthProvider);
    final g = async.valueOrNull;
    Future<void> claim(String path) async {
      await ref.read(apiProvider).post('/growth/$path/claim');
      ref.invalidate(growthProvider);
      ref.invalidate(walletProvider);
      if (context.mounted) playFx(context, 'gold_rain', seconds: 3);
    }

    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s('myLevel'))),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(growthProvider),
              )
            : loader,
      );
    }
    final level = g['level'] as int, points = g['points'] as int;
    final from = g['from'] as int, to = g['to'] as int;
    final next = g['nextReward'] == null ? null : asJson(g['nextReward']);
    final missions = mapList(g['missions'], (m) => m);
    final season = g['season'] == null ? null : asJson(g['season']);
    Widget mission(Json m) {
      final progress = m['progress'] as int, target = m['target'] as int;
      return ListTile(
        leading: Text(
          '${m['icon'] ?? '⭐'}',
          style: const TextStyle(fontSize: 24),
        ),
        title: Text(localName(m, s.arabic)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 5),
            _Bar(progress / target),
            const SizedBox(height: 3),
            Text(
              '${context.number(progress)} / ${context.number(target)}',
              style: context.text.labelSmall,
            ),
          ],
        ),
        trailing: m['claimed'] == true
            ? Icon(Icons.check_circle, color: context.colors.good)
            : m['ready'] == true
            ? Shine(
                child: BusyButton(
                  compact: true,
                  label: s('take'),
                  onPressed: () => claim('missions/${m['id']}'),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if ((m['coins'] as int) > 0) CoinText(m['coins'] as int),
                  Text(
                    '+${context.number(m['points'] as int)}⭐',
                    style: context.text.labelSmall,
                  ),
                ],
              ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(s('myLevel'))),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(growthProvider),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Precious(
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    LevelMedal(level, size: 104),
                    const SizedBox(height: 12),
                    _Bar((points - from) / (to - from)),
                    const SizedBox(height: 6),
                    Text(
                      '${context.number(points)} / ${context.number(to)}',
                      style: context.text.labelLarge?.copyWith(
                        color: Precious.light,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        '🔥 ${s('streakDays', {'n': context.number(g['days'] as int)})}',
                        if ((g['cap'] as int) > 0)
                          s('todayPoints', {
                            'n': context.number(g['today'] as int),
                            'all': context.number(g['cap'] as int),
                          }),
                      ].join('   '),
                      textAlign: TextAlign.center,
                      style: context.text.bodySmall?.copyWith(
                        color: Precious.light,
                      ),
                    ),
                    if (next != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          s('nextReward', {
                            'level': context.number(next['level'] as int),
                            'name': localName(next, s.arabic),
                          }),
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (season != null) _Season(season, onClaim: claim),
            for (final period in const ['daily', 'weekly'])
              if (missions.any((m) => m['period'] == period)) ...[
                Section(s('missions.$period')),
                Panel(
                  children: [
                    for (final m in missions)
                      if (m['period'] == period) mission(m),
                  ],
                ),
              ],
            Section(s('howToRise')),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(s('howToRiseBody'), style: context.text.bodyMedium),
            ),
          ],
        ),
      ),
    );
  }
}

class _Season extends ConsumerWidget {
  const _Season(this.data, {required this.onClaim});
  final Json data;
  final Future<void> Function(String) onClaim;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final season = asJson(data['season']);
    final points = data['points'] as int;
    final place = data['place'] as int;
    final rewards = mapList(data['rewards'], (r) => r);
    final ends = DateTime.parse(season['endsAt'] as String).toLocal();
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: Precious(
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            Positioned.fill(
              child: Opacity(
                opacity: .55,
                child: FxLoop(season['effect'] as String? ?? 'stars'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${season['icon'] ?? ''} ${localName(season, s.arabic)}',
                          style: context.text.titleLarge?.copyWith(
                            color: Precious.light,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => const _SeasonLeaders(),
                        ),
                        child: Text(
                          place > 0
                              ? s('placeN', {'n': context.number(place)})
                              : s('leaderboard'),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    localName(season, s.arabic, 'description'),
                    style: context.text.bodySmall?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  Text(
                    s('endsAt', {'time': context.when(ends)}),
                    style: context.text.labelSmall?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 124,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final r in rewards)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 10),
                            child: SizedBox(
                              width: 98,
                              child: Column(
                                children: [
                                  Text(
                                    '${r['icon'] ?? '🎁'}',
                                    style: const TextStyle(fontSize: 28),
                                  ),
                                  Text(
                                    localName(r, s.arabic),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.text.labelMedium?.copyWith(
                                      color: Precious.light,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  _Bar(points / (r['points'] as int)),
                                  const SizedBox(height: 4),
                                  if (r['claimed'] == true)
                                    const Icon(
                                      Icons.check_circle,
                                      color: Color(0xFF7CCBA2),
                                    )
                                  else if (r['ready'] == true)
                                    BusyButton(
                                      compact: true,
                                      label: s('take'),
                                      onPressed: () =>
                                          onClaim('season/${r['id']}'),
                                    )
                                  else
                                    Text(
                                      context.number(r['points'] as int),
                                      style: context.text.labelSmall?.copyWith(
                                        color: Precious.light,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final _seasonLeadersProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) async => mapList(
    await ref.read(apiProvider).get('/growth/season/leaders'),
    (j) => j,
  ),
);

class _SeasonLeaders extends ConsumerWidget {
  const _SeasonLeaders();
  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .6,
      child: ref
          .watch(_seasonLeadersProvider)
          .when(
            loading: () => loader,
            error: (e, _) => ErrorState(
              e,
              onRetry: () => ref.invalidate(_seasonLeadersProvider),
            ),
            data: (rows) => rows.isEmpty
                ? EmptyState(context.s('noWinners'))
                : ListView(
                    children: [
                      for (final (i, r) in rows.indexed)
                        PersonTile(
                          UserCard.fromJson(asJson(r['user'])),
                          subtitle: context.s('placeN', {
                            'n': context.number(i + 1),
                          }),
                          trailing: Text(
                            '${context.number(r['points'] as int)} ⭐',
                          ),
                        ),
                    ],
                  ),
          ),
    ),
  );
}
