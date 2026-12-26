import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'people.dart';
import 'spaces_state.dart';

final roomCategoriesProvider = FutureProvider<List<Json>>(
  (ref) async => mapList(await cachedGet(ref, '/rooms/categories'), (j) => j),
);

class SpaceImage extends StatelessWidget {
  const SpaceImage(this.space, {super.key, this.size = 46});
  final Space space;
  final double size;
  @override
  Widget build(BuildContext context) {
    final letter = RegExp(
      r'\p{L}',
      unicode: true,
    ).firstMatch(space.name)?.group(0);
    final fallback = ColoredBox(
      color: context.colors.raised,
      child: Center(
        child: Text(
          letter ?? '؟',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: size * .42,
            fontWeight: FontWeight.w700,
            color: context.colors.accentText,
          ),
        ),
      ),
    );
    // Places have square corners; people are round.
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .28),
      child: SizedBox(
        width: size,
        height: size,
        child: space.imageUrl == null
            ? fallback
            : CachedNetworkImage(
                imageUrl: space.imageUrl!,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => fallback,
              ),
      ),
    );
  }
}

/// People inside each room on the screen now. The tiles that are shown say which rooms; one question every 20
/// seconds answers for all of them.
class HereCounts extends Notifier<Map<String, int>> {
  final _shown = <String, int>{};
  bool _alive = true;

  @override
  Map<String, int> build() {
    final timer = Timer.periodic(const Duration(seconds: 20), (_) => _ask());
    ref.onDispose(() {
      _alive = false;
      timer.cancel();
    });
    return const {};
  }

  void show(String id) => _shown[id] = (_shown[id] ?? 0) + 1;
  void hide(String id) {
    final n = (_shown[id] ?? 1) - 1;
    if (n <= 0) {
      _shown.remove(id);
    } else {
      _shown[id] = n;
    }
  }

  Future<void> _ask() async {
    if (_shown.isEmpty) return;
    try {
      final ids = _shown.keys.take(25).join(',');
      final got = asJson(
        await ref.read(apiProvider).get('/rooms/here', query: {'ids': ids}),
      );
      if (_alive) {
        state = {...state, for (final e in got.entries) e.key: e.value as int};
      }
    } on ApiException {
      // The next round asks again.
    }
  }
}

final hereCountsProvider = NotifierProvider<HereCounts, Map<String, int>>(
  HereCounts.new,
);

/// "12 here now" for a room, kept fresh while its tile is on the screen.
class HereNow extends ConsumerStatefulWidget {
  const HereNow(this.space, {super.key});
  final Space space;
  @override
  ConsumerState<HereNow> createState() => _HereNowState();
}

class _HereNowState extends ConsumerState<HereNow> {
  late final HereCounts _counts = ref.read(hereCountsProvider.notifier);
  @override
  void initState() {
    super.initState();
    _counts.show(widget.space.id);
  }

  @override
  void dispose() {
    _counts.hide(widget.space.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n =
        ref.watch(hereCountsProvider)[widget.space.id] ?? widget.space.here;
    return Text(
      '🟢 ${context.s('hereNow', {'n': context.number(n)})}',
      maxLines: 1,
      style: context.text.labelSmall?.copyWith(
        color: n > 0 ? const Color(0xFF2FA36B) : context.colors.dim,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class SpaceTile extends StatelessWidget {
  const SpaceTile(this.space, {super.key, this.boosted = false, this.trailing});
  final Space space;
  final bool boosted;
  final Widget? trailing;

  Widget? _end(BuildContext context, String flag) {
    final c = context.colors;
    final unread = space.unread > 0
        ? Badge(
            backgroundColor: space.silent ? c.raised : c.accent,
            textColor: space.silent ? c.dim : c.onAccent,
            label: Text(context.number(space.unread)),
          )
        : null;
    final mark = flag.isEmpty
        ? null
        : Text(flag, style: const TextStyle(fontSize: 22));
    if (trailing != null) {
      return mark == null
          ? trailing
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [mark, const SizedBox(width: 6), trailing!],
            );
    }
    if (mark == null) return unread;
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        mark,
        if (unread != null) ...[const SizedBox(height: 4), unread],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = context.s;
    final badge = space.badge?['value'] as String?;
    final flag = space.isRoom ? flagOf(space.country) : '';
    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      leading: SpaceImage(space),
      title: Row(
        children: [
          if (badge != null) ...[
            RoomBadge(
              badge,
              glow: colorsOf([space.badge?['glow']]).firstOrNull,
            ),
            const SizedBox(width: 4),
          ],
          Flexible(child: RoomName(space)),
          if (space.live) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.graphic_eq,
              size: 18,
              color: c.warm,
              semanticLabel: s('audioLive'),
            ),
          ],
          if (space.playing > 0)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: Text('🎮', semanticsLabel: s('gamesNow')),
            ),
          if (space.inBattle)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Text('⚔️', semanticsLabel: s('game.pk')),
            ),
          if (space.silent) ...[
            const SizedBox(width: 6),
            Icon(Icons.notifications_off_outlined, size: 16, color: c.dim),
          ],
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // A room shows who is inside right now, not only who ever joined.
          if (space.isRoom) HereNow(space),
          Text(
            [
              s('members', {'n': context.number(space.memberCount)}),
              if (space.description.isNotEmpty &&
                  !(space.joined && !space.isRoom))
                space.description,
            ].join('، '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      // The flag stands at the far end of the row, facing the name.
      trailing: _end(context, flag),
      onTap: () {
        spaceHints[space.path] = space.json;
        context.push(space.path);
      },
    );
    final framed = space.frame == null
        ? tile
        : RoomFrame(space.frame!, child: tile);
    if (!boosted) return framed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.warm.withAlpha(150)),
          gradient: LinearGradient(
            colors: [c.warm.withAlpha(46), c.warm.withAlpha(12)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, top: 8),
              child: Text(
                s('boostedRoom'),
                style: context.text.labelSmall?.copyWith(color: c.warm),
              ),
            ),
            framed,
          ],
        ),
      ),
    );
  }
}

/// A room's name in the list, in the colors bought for it, shining if they shine.
class RoomName extends StatelessWidget {
  const RoomName(this.space, {super.key, this.style});
  final Space space;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final look = space.nameLook;
    final colors = colorsOf(look?['colors']);
    Widget text = Text(
      space.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (style ?? context.text.titleMedium)?.copyWith(
        color: colors.length < 2 ? null : Colors.white,
        fontWeight: colors.length < 2 ? null : FontWeight.w800,
      ),
    );
    if (colors.length < 2) return text;
    text = ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (box) => LinearGradient(colors: colors).createShader(box),
      child: text,
    );
    return look?['shine'] == true ? Shine(child: text) : text;
  }
}

/// The badge bought for a room, next to its name, with a soft light that breathes.
class RoomBadge extends StatefulWidget {
  const RoomBadge(this.value, {super.key, this.glow});
  final String value;
  final Color? glow;
  @override
  State<RoomBadge> createState() => _RoomBadgeState();
}

class _RoomBadgeState extends State<RoomBadge>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.still) {
      _t.stop();
    } else if (!_t.isAnimating) {
      _t.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glow = widget.glow ?? context.colors.warm;
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: glow.withAlpha((60 + 90 * _t.value).round()),
              blurRadius: 6 + 6 * _t.value,
            ),
          ],
        ),
        child: Transform.scale(scale: 1 + .08 * _t.value, child: child),
      ),
      child: Text(widget.value, style: const TextStyle(fontSize: 17)),
    );
  }
}

/// A frame bought for a room: a ring of light that turns around the row in the list.
class RoomFrame extends StatefulWidget {
  const RoomFrame(this.render, {super.key, required this.child});
  final Json render;
  final Widget child;
  @override
  State<RoomFrame> createState() => _RoomFrameState();
}

class _RoomFrameState extends State<RoomFrame>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: switch (widget.render['style']) {
        'fire' => 1800,
        'neon' => 2600,
        _ => 4200,
      },
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.still) {
      _t.stop();
    } else if (!_t.isAnimating) {
      _t.repeat();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var colors = colorsOf(widget.render['colors']);
    if (colors.length < 2) colors = [context.colors.warm, Colors.white];
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, child) => CustomPaint(
          foregroundPainter: _FramePainter(colors, _t.value),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              color: Color.alphaBlend(colors.first.withAlpha(22), c.canvas),
              boxShadow: [
                BoxShadow(
                  color: colors[1].withAlpha(
                    (50 + 40 * (0.5 + 0.5 * math.sin(_t.value * math.pi * 2)))
                        .round(),
                  ),
                  blurRadius: 10,
                ),
              ],
            ),
            child: child,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.colors, this.turn);
  final List<Color> colors;
  final double turn;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(
      rect.deflate(1),
      const Radius.circular(18),
    );
    final ring = [...colors, colors.first];
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..shader = SweepGradient(
          colors: ring,
          transform: GradientRotation(turn * math.pi * 2),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.turn != turn;
}

/// An invitation link names its place: samar://join/room/CODE or samar://join/group/CODE.
({String kind, String code})? parseInvite(String text) {
  final m = RegExp(r'join/(room|group)/([A-Za-z0-9_-]{16})$')
      .firstMatch(text.trim());
  return m == null ? null : (kind: m[1]!, code: m[2]!);
}

Future<void> joinByLink(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  final text = await askText(context, s('joinByLink'), hint: s('linkHint'));
  if (text == null || !context.mounted) return;
  final link = parseInvite(text);
  if (link == null) return toast(context, s('badLink'));
  await attempt(context, () async {
    final space = Space(
      link.kind,
      asJson(
        await ref.read(apiProvider).post('/${link.kind}s/join/${link.code}'),
      ),
    );
    ref.invalidate(mySpacesProvider(link.kind));
    if (context.mounted) context.push(space.path);
  });
}

class RoomsScreen extends ConsumerStatefulWidget {
  const RoomsScreen({super.key});
  @override
  ConsumerState<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends ConsumerState<RoomsScreen> {
  static const _sections = [
    'popular',
    'boosted',
    'live',
    'active',
    'new',
    'featured',
    'recommended',
    'favorites',
    'mine',
  ];
  String _section = 'popular', _q = '';
  String? _category, _country;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final categories =
        ref.watch(roomCategoriesProvider).valueOrNull ?? const <Json>[];
    final mine = _section == 'mine';
    return Scaffold(
      appBar: AppBar(
        title: Text(s('rooms')),
        actions: [
          IconButton(
            tooltip: s('joinByLink'),
            icon: const Icon(Icons.link),
            onPressed: () => joinByLink(context, ref),
          ),
          IconButton(
            tooltip: s('search'),
            icon: const Icon(Icons.search),
            onPressed: () async {
              final q = await askText(context, s('searchRooms'), initial: _q);
              setState(() => _q = q ?? '');
            },
          ),
          IconButton(
            tooltip: s('country'),
            icon: Icon(_country == null ? Icons.public : Icons.public_off),
            onPressed: () async {
              if (_country != null) return setState(() => _country = null);
              final pick = await choose<String>(context, [
                for (final e in countries.entries)
                  (
                    value: e.key,
                    label: s.arabic ? e.value.$1 : e.value.$2,
                    icon: null,
                  ),
              ], title: s('country'));
              if (pick != null) setState(() => _country = pick);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'room',
        tooltip: s('createRoom'),
        onPressed: () => context.push('/create/room'),
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final x in _sections)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(s('rooms.$x')),
                      selected: _section == x,
                      onSelected: (_) => setState(() => _section = x),
                    ),
                  ),
              ],
            ),
          ),
          if (!mine)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final c in categories)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text('${c['icon']} ${localName(c, s.arabic)}'),
                        selected: _category == c['id'],
                        onSelected: (on) => setState(
                          () => _category = on ? c['id'] as String : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (_q.isNotEmpty)
            ListTile(
              dense: true,
              title: Text('${s('search')}: $_q'),
              trailing: IconButton(
                tooltip: s('cancel'),
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _q = ''),
              ),
            ),
          Expanded(
            child: PagedList<Space>(
              path: mine ? '/rooms/mine' : '/rooms/discover',
              query: mine
                  ? const {}
                  : {
                      'section': _section,
                      if (_category != null) 'category': _category,
                      if (_country != null) 'country': _country,
                      if (_q.isNotEmpty) 'q': _q,
                    },
              parse: (j) => Space('room', j),
              lead: (page) => [
                for (final j in mapList(page['boosted'], (j) => j))
                  SpaceTile(Space('room', j), boosted: true),
              ],
              empty: s('noRooms'),
              emptyAction: s('createRoom'),
              onEmptyAction: () => context.push('/create/room'),
              builder: (context, r, _) =>
                  Appear(key: ValueKey(r.id), child: SpaceTile(r)),
            ),
          ),
        ],
      ),
    );
  }
}

class GroupsScreen extends ConsumerWidget {
  const GroupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final mine = ref.watch(mySpacesProvider('group'));
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s('groups')),
          actions: [
            IconButton(
              tooltip: s('joinByLink'),
              icon: const Icon(Icons.link),
              onPressed: () => joinByLink(context, ref),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: s('myGroups')),
              Tab(text: s('invitations')),
              Tab(text: s('sentRequests')),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton(
          heroTag: 'group',
          tooltip: s('createGroup'),
          onPressed: () => context.push('/create/group'),
          child: const Icon(Icons.group_add_outlined),
        ),
        body: TabBarView(
          children: [
            mine.when(
              skipLoadingOnRefresh: true,
              loading: () => loader,
              error: (e, _) => ErrorState(
                e,
                onRetry: () => ref.invalidate(mySpacesProvider('group')),
              ),
              data: (list) => list.isEmpty
                  ? EmptyState(
                      s('noGroups'),
                      action: s('createGroup'),
                      onAction: () => context.push('/create/group'),
                    )
                  : RefreshIndicator(
                      onRefresh: () =>
                          ref.refresh(mySpacesProvider('group').future),
                      child: ListView(
                        children: [
                          for (final g in list)
                            SpaceTile(g, key: ValueKey(g.id)),
                        ],
                      ),
                    ),
            ),
            for (final state in const ['invited', 'pending'])
              PagedList<Space>(
                path: '/groups/mine',
                query: {'state': state},
                parse: (j) => Space('group', j),
                empty: s(state == 'invited' ? 'noInvitations' : 'noRequests'),
                builder: (context, g, remove) => SpaceTile(
                  g,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (state == 'invited')
                        BusyButton(
                          compact: true,
                          label: s('join'),
                          onPressed: () async {
                            await ref.read(apiProvider).post('${g.path}/join');
                            ref.invalidate(mySpacesProvider('group'));
                            remove();
                          },
                        ),
                      IconButton(
                        tooltip: s('reject'),
                        icon: const Icon(Icons.close),
                        onPressed: () => attempt(context, () async {
                          await ref.read(apiProvider).post('${g.path}/leave');
                          remove();
                        }),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Create, or edit when [space] is given.
class SpaceForm extends ConsumerStatefulWidget {
  const SpaceForm(this.kind, {super.key, this.space});
  final String kind;
  final Space? space;
  @override
  ConsumerState<SpaceForm> createState() => _SpaceFormState();
}

class _SpaceFormState extends ConsumerState<SpaceForm> {
  late final _old = widget.space;
  late final _name = TextEditingController(text: _old?.name);
  late final _about = TextEditingController(text: _old?.description);
  late final _rules = TextEditingController(text: _old?.rules);
  late final _welcome = TextEditingController(text: _old?.welcome);
  late String _join =
      _old?.joinMode ?? (widget.kind == 'room' ? 'open' : 'invite');
  late String? _category = _old?.json['category'] as String?;
  late String? _country =
      _old?.json['country'] as String? ?? ref.read(meProvider)?.country;
  late bool _listed = _old?.json['listed'] as bool? ?? true;
  late String _music = _old?.json['music'] as String? ?? 'everyone';
  late String _board = _old?.json['board'] as String? ?? 'everyone';

  @override
  void dispose() {
    for (final c in [_name, _about, _rules, _welcome]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final room = widget.kind == 'room';
    final api = ref.read(apiProvider);
    final body = {
      'name': _name.text.trim(),
      'description': _about.text.trim(),
      'rules': _rules.text.trim(),
      'welcome': _welcome.text.trim(),
      'joinMode': _join,
      if (room) ...{
        'category': _category,
        'country': _country,
        'listed': _listed,
        'music': _music,
        'board': _board,
        if (_old == null) 'language': context.s.lang,
      },
    };
    final saved = Space(
      widget.kind,
      asJson(
        _old == null
            ? await api.post('/${widget.kind}s', body)
            : await api.patch(_old.path, body),
      ),
    );
    ref.invalidate(mySpacesProvider(widget.kind));
    if (!mounted) return;
    if (_old == null) {
      context.pushReplacement(saved.path);
    } else {
      ref.invalidate(spaceProvider((kind: widget.kind, id: saved.id)));
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final room = widget.kind == 'room';
    final categories =
        ref.watch(roomCategoriesProvider).valueOrNull ?? const <Json>[];
    final category = categories.where((c) => c['id'] == _category).firstOrNull;
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          s(
            _old != null
                ? 'edit'
                : room
                ? 'createRoom'
                : 'createGroup',
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            maxLength: 60,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: s('displayName')),
          ),
          gap,
          TextField(
            controller: _about,
            maxLength: 1000,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(labelText: s('about')),
          ),
          gap,
          for (final j in const ['open', 'approval', 'invite'])
            ListTile(
              title: Text(s('join.$j')),
              subtitle: Text(s('join.$j.body')),
              trailing: _join == j
                  ? Icon(Icons.check_circle, color: context.colors.accentText)
                  : const Icon(Icons.circle_outlined),
              onTap: () => setState(() => _join = j),
            ),
          if (room) ...[
            ListTile(
              title: Text(s('category')),
              trailing: Text(
                category == null ? s('notSet') : localName(category, s.arabic),
              ),
              onTap: () async {
                final pick = await choose<String>(context, [
                  for (final c in categories)
                    (
                      value: c['id'] as String,
                      label: '${c['icon']} ${localName(c, s.arabic)}',
                      icon: null,
                    ),
                ], selected: _category);
                if (pick != null) setState(() => _category = pick);
              },
            ),
            ListTile(
              title: Text(s('country')),
              trailing: Text(placeText(context, null, _country) ?? s('notSet')),
              onTap: () async {
                final pick = await choose<String>(context, [
                  (value: '', label: s('notSet'), icon: null),
                  for (final e in countries.entries)
                    (
                      value: e.key,
                      label: s.arabic ? e.value.$1 : e.value.$2,
                      icon: null,
                    ),
                ], selected: _country);
                if (pick != null) {
                  setState(() => _country = pick.isEmpty ? null : pick);
                }
              },
            ),
            SwitchListTile(
              title: Text(s('listed')),
              value: _listed,
              onChanged: (v) => setState(() => _listed = v),
            ),
            ListTile(
              leading: const Icon(Icons.music_note_outlined),
              title: Text(s('room.music')),
              subtitle: Text(s('room.music.$_music')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final pick = await choose<String>(context, [
                  for (final v in const ['everyone', 'staff', 'off'])
                    (value: v, label: s('room.music.$v'), icon: null),
                ], selected: _music);
                if (pick != null) setState(() => _music = pick);
              },
            ),
            ListTile(
              leading: const Icon(Icons.campaign_outlined),
              title: Text(s('room.board')),
              subtitle: Text(s('room.board.$_board')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final pick = await choose<String>(context, [
                  for (final v in const ['everyone', 'stage', 'staff', 'off'])
                    (value: v, label: s('room.board.$v'), icon: null),
                ], selected: _board);
                if (pick != null) setState(() => _board = pick);
              },
            ),
          ],
          gap,
          TextField(
            controller: _rules,
            maxLength: 3000,
            minLines: 2,
            maxLines: 8,
            decoration: InputDecoration(labelText: s('rules')),
          ),
          gap,
          TextField(
            controller: _welcome,
            maxLength: 500,
            decoration: InputDecoration(labelText: s('welcomeMessage')),
          ),
          gap,
          BusyButton(
            label: s('save'),
            onPressed: _name.text.trim().length < 2 ? null : _save,
          ),
        ],
      ),
    );
  }
}
