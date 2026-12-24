import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'gifts.dart';
import 'space_screen.dart';

final dailyProvider = FutureProvider.autoDispose<Json>((ref) async {
  ref.watch(myIdProvider);
  return asJson(await cachedGet(ref, '/wallet/daily'));
});

/// Seven days of coins in a row. A missed day starts again from the first.
class DailyGift extends ConsumerWidget {
  const DailyGift({super.key, this.hideWhenTaken = false});
  final bool hideWhenTaken;

  Future<void> _take(BuildContext context, WidgetRef ref) async {
    final ok = await attempt(
      context,
      () => ref.read(apiProvider).post('/wallet/daily'),
      done: context.s('dailyTaken'),
    );
    if (ok && context.mounted) playFx(context, 'gold_rain', seconds: 3);
    ref.invalidate(dailyProvider);
    ref.invalidate(walletProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final c = context.colors;
    final d = ref.watch(dailyProvider).valueOrNull;
    if (d == null || d['enabled'] != true) return const SizedBox.shrink();
    final claimed = d['claimed'] as bool;
    if (claimed && hideWhenTaken) return const SizedBox.shrink();
    final days = (d['days'] as List).cast<int>();
    final streak = d['streak'] as int;
    // Today's place in the row of days.
    final today = (claimed ? streak - 1 : streak) % days.length;
    return Panel(
      lines: false,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(s('daily'), style: context.text.titleMedium),
                  ),
                  Text(
                    s('streak', {'n': context.number(streak)}),
                    style: context.text.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final (i, coins) in days.take(7).indexed)
                    Expanded(
                      child: Container(
                        margin: const EdgeInsetsDirectional.only(end: 4),
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        decoration: BoxDecoration(
                          gradient: i == today && !claimed
                              ? SamarColors.gold
                              : null,
                          color: c.raised,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              i < today || (claimed && i == today)
                                  ? Icons.check_circle
                                  : Icons.monetization_on,
                              size: 17,
                              color: i == today && !claimed
                                  ? Precious.ink
                                  : i <= today
                                  ? c.good
                                  : c.warm,
                            ),
                            Text(
                              context.number(coins),
                              style: context.text.labelSmall?.copyWith(
                                color: i == today && !claimed
                                    ? Precious.ink
                                    : c.dim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (!claimed) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: BusyButton(
                    label: s('takeDaily', {
                      'n': context.number(d['next'] as int),
                    }),
                    onPressed: () => _take(context, ref),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// My words when I enter a room, in the color I choose, with the real banner above the form.
class EntryMessageScreen extends ConsumerStatefulWidget {
  const EntryMessageScreen({super.key});
  @override
  ConsumerState<EntryMessageScreen> createState() => _EntryMessageState();
}

class _EntryMessageState extends ConsumerState<EntryMessageScreen> {
  static const _colors = [
    '#F2D79B', '#FFFFFF', '#FFB13D', '#FF7A59', '#FF6B8B', '#F49AC8', //
    '#C79BFF', '#8FA8FF', '#63C8FF', '#5FE0C8', '#7FE08A', '#D8E45C', //
  ];
  final _text = TextEditingController();
  String _color = _colors.first;
  bool? _allowed;
  Object? _error;
  int _played = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _show(Json j) => setState(() {
    _allowed = j['allowed'] as bool;
    _text.text = j['text'] as String;
    _color = j['color'] as String;
    _error = null;
  });

  Future<void> _load() async {
    try {
      final j = asJson(await ref.read(apiProvider).get('/store/entry-message'));
      if (mounted) _show(j);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save() async {
    final j = asJson(
      await ref.read(apiProvider).put('/store/entry-message', {
        'text': _text.text.trim(),
        'color': _color,
      }),
    );
    if (!mounted) return;
    _show(j);
    toast(context, context.s('saved'));
  }

  Future<void> _custom() async {
    final text = await askText(
      context,
      context.s('customColor'),
      initial: _color,
      hint: '#FFB13D',
      maxLength: 7,
    );
    if (text == null || !mounted) return;
    if (colorsOf([text]).isEmpty) {
      toast(context, context.s('badColor'));
    } else {
      setState(() => _color = text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final me = ref.watch(meProvider);
    if (me == null) return const SizedBox.shrink();
    final look = ref.watch(meLookProvider);
    final words = _text.text.trim();
    final effect = look.item('entrance')?['effect'] as String?;
    return Scaffold(
      appBar: AppBar(title: Text(s('entryMessage'))),
      body: _allowed == null
          ? _error == null
                ? loader
                : ErrorState(_error!, onRetry: _load)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                EntranceBanner(
                  key: ValueKey(_played),
                  UserCard.fromJson({...me.json, 'look': look.json}),
                  {
                    'text': words.isEmpty ? s('entryHint') : words,
                    'color': _color,
                  },
                ),
                Center(
                  child: TextButton(
                    onPressed: () {
                      setState(() => _played++);
                      if (effect != null) playFx(context, effect);
                    },
                    child: Text(s('playAgain')),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _text,
                  maxLength: 80,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: s('entryMessage'),
                    hintText: s('entryHint'),
                  ),
                ),
                const SizedBox(height: 8),
                Text(s('entryColor'), style: context.text.titleMedium),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final hex in _colors)
                      InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: () => setState(() => _color = hex),
                        child: Semantics(
                          label: hex,
                          selected: _color == hex,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colorsOf([hex]).first,
                              border: Border.all(
                                color: _color == hex
                                    ? context.colors.accent
                                    : context.colors.line,
                                width: _color == hex ? 3.5 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ActionChip(
                      avatar: Icon(
                        Icons.palette_outlined,
                        size: 18,
                        color: _colors.contains(_color)
                            ? null
                            : colorsOf([_color]).first,
                      ),
                      label: Text(s('customColor')),
                      onPressed: _custom,
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (_allowed!)
                  BusyButton(label: s('save'), onPressed: _save)
                else
                  Precious(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(s('entryLocked'), textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () =>
                              context.push('/vip').then((_) => _load()),
                          child: Text(s('becomeVip')),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: () => context
                              .push('/store/products?category=entries')
                              .then((_) => _load()),
                          child: Text(s('buyPass')),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Who spent the most, who bought the most, who gave and who received. Inside a room: its supporters.
/// The moving art the team uploads for the leaderboard: first, second, third and header.
final rankingArtProvider = FutureProvider<Map<String, String>>((ref) async {
  final data = asJson(await ref.read(apiProvider).get('/ranks/top-art'));
  return {
    for (final a in mapList(data['items'], (j) => j))
      if ((a['animationUrl'] as String? ?? '').isNotEmpty)
        a['place'] as String: a['animationUrl'] as String,
  };
});

class TopScreen extends ConsumerStatefulWidget {
  const TopScreen({super.key, this.roomId});
  final String? roomId;
  @override
  ConsumerState<TopScreen> createState() => _TopScreenState();
}

class _TopScreenState extends ConsumerState<TopScreen> {
  late String _by = widget.roomId == null ? 'all' : 'sent';
  int _days = 30;
  Future<({List<Json> rows, Json? me})>? _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  Future<({List<Json> rows, Json? me})> _load() async {
    final api = ref.read(apiProvider);
    if (_by == 'agents') {
      final page = asJson(
        await api.get('/ranks/agents/top', query: {'days': _days}),
      );
      return (rows: mapList(page['items'], (j) => j), me: null);
    }
    if (_by == 'sent' || _by == 'received') {
      final rows = await api.get(
        '/gifts/leaderboard',
        query: {
          'by': _by,
          'days': _days > 90 ? 90 : _days,
          if (widget.roomId != null) 'roomId': widget.roomId,
        },
      );
      return (rows: mapList(rows, (j) => j), me: null);
    }
    final page = asJson(
      await api.get('/store/top', query: {'by': _by, 'days': _days}),
    );
    return (rows: mapList(page['items'], (j) => j), me: asJson(page['me']));
  }

  void _again([VoidCallback? change]) => setState(() {
    change?.call();
    _data = _load();
  });

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Widget chips<T>(List<(T, String)> all, T now, void Function(T) pick) =>
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              for (final (value, label) in all)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(s(label)),
                    selected: now == value,
                    onSelected: (_) => _again(() => pick(value)),
                  ),
                ),
            ],
          ),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(s(widget.roomId == null ? 'leaderboard' : 'roomTop')),
      ),
      body: Column(
        children: [
          chips<String>(
            [
              if (widget.roomId == null) ...const [
                ('all', 'top.all'),
                ('store', 'top.store'),
              ],
              if (widget.roomId == null) ('agents', 'agentsTop'),
              ...const [('sent', 'top.sent'), ('received', 'top.received')],
            ],
            _by,
            (v) => _by = v,
          ),
          chips<int>(
            const [
              (1, 'top.day'),
              (7, 'top.week'),
              (30, 'top.month'),
              (90, 'top.season'),
            ],
            _days,
            (v) => _days = v,
          ),
          Expanded(
            child: FutureBuilder(
              key: ValueKey('$_by$_days'),
              future: _data,
              builder: (context, snap) {
                if (snap.hasError) {
                  return ErrorState(snap.error!, onRetry: _again);
                }
                final data = snap.data;
                if (data == null) return loader;
                if (data.rows.isEmpty) return EmptyState(s('nobodyYet'));
                final rest = data.rows.skip(3).toList();
                final art =
                    ref.watch(rankingArtProvider).valueOrNull ?? const {};
                return ListView(
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Precious(
                        padding: const EdgeInsets.fromLTRB(8, 18, 8, 16),
                        child: Column(
                          children: [
                            if (art['header'] case final h?)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: SizedBox(height: 96, child: ArtView(h)),
                              ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final place in const [2, 1, 3])
                                  Expanded(
                                    child: place > data.rows.length
                                        ? const SizedBox.shrink()
                                        : Appear(
                                            index: place * 3,
                                            from: 40,
                                            child: _Winner(
                                              data.rows[place - 1],
                                              place,
                                              art:
                                                  art[const {
                                                    1: 'first',
                                                    2: 'second',
                                                    3: 'third',
                                                  }[place]],
                                            ),
                                          ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (data.me case final me? when me['total'] as int > 0)
                      Panel(
                        children: [
                          ListTile(
                            leading: const Icon(Icons.person_outline),
                            title: Text(
                              me['rank'] == null
                                  ? s('myTotal')
                                  : s('myRank', {
                                      'n': context.number(me['rank'] as int),
                                    }),
                            ),
                            trailing: CoinText(me['total'] as int),
                          ),
                        ],
                      ),
                    if (rest.isNotEmpty)
                      Panel(
                        children: [
                          for (final (i, r) in rest.indexed)
                            Appear(
                              index: i,
                              child: PersonTile(
                                UserCard.fromJson(asJson(r['user'])),
                                subtitle: s('rank', {
                                  'n': context.number(i + 4),
                                }),
                                trailing: CoinText(r['total'] as int),
                                onTap: () => context.push(
                                  '/users/${asJson(r['user'])['id']}',
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Winner extends StatelessWidget {
  const _Winner(this.row, this.place, {this.art});
  final Json row;
  final int place;

  /// From the dashboard: a moving crown, flames, wings… above the picture.
  final String? art;
  @override
  Widget build(BuildContext context) {
    final u = UserCard.fromJson(asJson(row['user']));
    final metal = switch (place) {
      1 => const ['#F8DE9A', '#C8923A'],
      2 => const ['#F2F5FA', '#98A3B8'],
      _ => const ['#EBB98C', '#9A5A30'],
    };
    final size = place == 1 ? 86.0 : 66.0;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => context.push('/users/${u.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (art != null)
              SizedBox.square(
                dimension: place == 1 ? 62 : 48,
                child: ArtView(art!),
              ),
            Avatar(
              name: u.displayName,
              url: u.avatarUrl,
              size: size,
              frame: art != null
                  ? null
                  : {'style': place == 1 ? 'crown' : 'ring', 'colors': metal},
            ),
            const SizedBox(height: 6),
            Text(
              context.number(place),
              style: context.text.titleLarge?.copyWith(
                color: colorsOf(metal).first,
              ),
            ),
            NameText.of(
              u,
              center: true,
              style: context.text.labelLarge?.copyWith(color: Precious.light),
            ),
            CoinText(
              row['total'] as int,
              style: context.text.labelMedium?.copyWith(
                color: Precious.light.withAlpha(200),
              ),
            ),
            if (place == 1) const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }
}
