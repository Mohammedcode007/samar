import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../fx/sounds.dart';
import '../games/arena.dart';
import '../shared/widgets.dart';
import 'gifts.dart';

/// My cards for «ساحة سمر»: the free chest, my deck of five, and every card to buy or level up.
final arenaProvider = FutureProvider.autoDispose<Json>(
  (ref) async => asJson(await ref.read(apiProvider).get('/arena')),
);

class ArenaScreen extends ConsumerStatefulWidget {
  const ArenaScreen({super.key});
  @override
  ConsumerState<ArenaScreen> createState() => _ArenaScreenState();
}

class _ArenaScreenState extends ConsumerState<ArenaScreen> {
  Json? _col;

  Json? get col => _col ?? ref.watch(arenaProvider).valueOrNull;
  void _set(dynamic j) {
    setState(() => _col = asJson(j));
    ref.invalidate(walletProvider);
  }

  Future<void> _chest() async {
    final api = ref.read(apiProvider);
    Json? got;
    final ok = await attempt(
      context,
      () async => got = asJson(await api.post('/arena/chest')),
    );
    if (!ok || got == null || !mounted) return;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: .88),
      pageBuilder: (_, __, ___) => ChestOpening(result: got!),
    );
    if (mounted) _set(got!['collection']);
  }

  Future<void> _card(Json c) async {
    final s = context.s;
    final def = arenaCards[c['key']]!;
    final level = c['level'] as int;
    final deck = (col!['deck'] as List).cast<String>();
    final api = ref.read(apiProvider);
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: arenaDeep,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ArenaCard(
                def: def,
                level: math.max(1, level),
                owned: level > 0,
                width: 190,
              ),
              const SizedBox(height: 12),
              Text(
                s('arena.about.${def.kind}'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              if (c['nextValue'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    s('arena.next', {
                      'a': context.number(c['value'] as int),
                      'b': context.number(c['nextValue'] as int),
                    }),
                    style: const TextStyle(
                      color: Color(0xFF2CF59B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              if (level == 0)
                FilledButton.icon(
                  icon: const Icon(Icons.shopping_bag_outlined),
                  label: Text(
                    s('arena.buy', {'n': context.number(c['price'] as int)}),
                  ),
                  onPressed: () => Navigator.pop(context, 'buy'),
                )
              else ...[
                if (c['upgrade'] != null)
                  FilledButton.icon(
                    icon: const Icon(Icons.upgrade),
                    label: Text(
                      s('arena.upgradeCoins', {
                        'n': context.number(c['upgrade'] as int),
                      }),
                    ),
                    onPressed: () => Navigator.pop(context, 'up'),
                  ),
                if (c['upgradeShards'] != null)
                  TextButton(
                    onPressed:
                        (col!['shards'] as int) >= (c['upgradeShards'] as int)
                        ? () => Navigator.pop(context, 'shards')
                        : null,
                    child: Text(
                      s('arena.upgradeShards', {
                        'n': context.number(c['upgradeShards'] as int),
                        'have': context.number(col!['shards'] as int),
                      }),
                    ),
                  ),
                if (!deck.contains(c['key']))
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context, 'deck'),
                    child: Text(s('arena.toDeck')),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'deck') {
      final slot = await _askSlot(deck);
      if (slot == null || !mounted) return;
      final next = [...deck]..[slot] = c['key'] as String;
      await attempt(
        context,
        () async => _set(await api.put('/arena/deck', {'deck': next})),
      );
      return;
    }
    final done = await attempt(context, () async {
      _set(switch (pick) {
        'buy' => await api.post('/arena/cards/${c['key']}/buy', {
          'idempotencyKey': newClientId(),
        }),
        _ => await api.post('/arena/cards/${c['key']}/upgrade', {
          'idempotencyKey': newClientId(),
          'pay': pick == 'shards' ? 'shards' : 'coins',
        }),
      });
    });
    if (done && mounted) {
      HapticFeedback.mediumImpact();
      toast(context, s(pick == 'buy' ? 'arena.bought' : 'arena.upgraded'));
    }
  }

  Future<int?> _askSlot(List<String> deck) => showModalBottomSheet<int>(
    context: context,
    backgroundColor: arenaDeep,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.s('arena.replace'),
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (i, k) in deck.indexed)
                  if (arenaCards[k] case final def?)
                    Padding(
                      padding: const EdgeInsets.all(3),
                      child: ArenaCard(
                        def: def,
                        width: 62,
                        moving: false,
                        onTap: () => Navigator.pop(context, i),
                      ),
                    ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    ref.watch(gameSoundsProvider); // keeps the arena sounds on or off as set
    final c = col;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: arenaDeep,
      appBar: AppBar(
        backgroundColor: arenaDeep,
        foregroundColor: Colors.white,
        title: Text(s('game.arena')),
        actions: [
          IconButton(
            tooltip: s('arena.howTitle'),
            icon: const Icon(Icons.help_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(s('arena.howTitle')),
                content: SingleChildScrollView(child: Text(s('arena.how'))),
              ),
            ),
          ),
        ],
      ),
      body: c == null
          ? (ref.watch(arenaProvider).hasError
                ? ErrorState(
                    ref.watch(arenaProvider).error!,
                    onRetry: () => ref.invalidate(arenaProvider),
                  )
                : loader)
          : RefreshIndicator(
              onRefresh: () async {
                _col = null;
                ref.invalidate(arenaProvider);
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 32),
                children: [
                  _ChestBanner(col: c, onOpen: _chest),
                  const SizedBox(height: 18),
                  Text(
                    s('arena.deck'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: (width - 40) / 5 * 1.42 + 12,
                    child: Row(
                      children: [
                        for (final k in (c['deck'] as List).cast<String>())
                          if (arenaCards[k] case final def?)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                child: ArenaCard(
                                  def: def,
                                  level:
                                      mapList(c['cards'], (x) => x).firstWhere(
                                            (x) => x['key'] == k,
                                          )['level']
                                          as int,
                                  width: (width - 40) / 5,
                                  moving: false,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Text(
                        s('arena.allCards'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '💎 ${context.number(c['shards'] as int)}',
                        style: const TextStyle(
                          color: Color(0xFF9FE6FF),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 12,
                    children: [
                      for (final card in mapList(c['cards'], (x) => x))
                        if (arenaCards[card['key']] case final def?)
                          ArenaCard(
                            def: def,
                            level: math.max(1, card['level'] as int),
                            owned: (card['level'] as int) > 0,
                            price: card['price'] as int?,
                            width: (width - 48) / 2,
                            onTap: () => _card(card),
                          ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

class _ChestBanner extends StatelessWidget {
  const _ChestBanner({required this.col, required this.onOpen});
  final Json col;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final free = col['freeChest'] == true;
    final keys = col['keys'] as int? ?? 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F3B4A), Color(0xFF111A33), Color(0xFF2A0F2E)],
        ),
        border: Border.all(color: const Color(0x334FE3FF)),
        boxShadow: const [BoxShadow(color: Color(0x334FE3FF), blurRadius: 24)],
      ),
      child: Row(
        children: [
          ArtView('$apiUrl/art/arena/chest.json', size: 112),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s('arena.chest'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  free
                      ? s('arena.chestFree')
                      : keys > 0
                      ? s('arena.chestKeys', {'n': context.number(keys)})
                      : s('arena.chestTomorrow'),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  s('arena.stats', {
                    'w': context.number(col['wins'] as int? ?? 0),
                    'p': context.number(col['played'] as int? ?? 0),
                    'c': context.number(col['coinsToday'] as int? ?? 0),
                    'cap': context.number(col['coinCap'] as int? ?? 0),
                  }),
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                const SizedBox(height: 8),
                if (free || keys > 0)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(30),
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF2E6E), Color(0xFFFF6A3D)],
                      ),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(30),
                        onTap: onOpen,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 8,
                          ),
                          child: Text(
                            s('arena.open'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The chest shakes, bursts into light, and the card turns over in the middle with its rarity's glow.
class ChestOpening extends StatefulWidget {
  const ChestOpening({super.key, required this.result});
  final Json result;
  @override
  State<ChestOpening> createState() => _ChestOpeningState();
}

class _ChestOpeningState extends State<ChestOpening>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  @override
  void initState() {
    super.initState();
    _t.forward();
    ArenaAudio.play('shake');
    Future.delayed(const Duration(milliseconds: 1300), () {
      HapticFeedback.heavyImpact();
      ArenaAudio.play('open');
    });
    final got = arenaCards[asJson(widget.result['card'])['key']];
    if (got?.rarity == 'legendary') {
      Future.delayed(
        const Duration(milliseconds: 1800),
        () => ArenaAudio.play('legendary', volume: .8),
      );
    }
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final card = asJson(widget.result['card']);
    final def = arenaCards[card['key']];
    final rare = arenaRarity[def?.rarity] ?? Colors.white;
    final dup = widget.result['duplicate'] == true;
    return Material(
      color: Colors.transparent,
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, _) {
          final v = _t.value;
          final shake = v < .4 ? math.sin(v * 90) * 10 * (v / .4) : 0.0;
          final flash = v < .4 ? 0.0 : (1 - ((v - .4) / .15)).clamp(0.0, 1.0);
          final turn = ((v - .45) / .3).clamp(0.0, 1.0);
          final rays = ((v - .4) / .6).clamp(0.0, 1.0);
          return Stack(
            alignment: Alignment.center,
            children: [
              if (v >= .4)
                Transform.rotate(
                  angle: v * 2,
                  child: Opacity(
                    opacity: rays * .9,
                    child: CustomPaint(
                      size: const Size(520, 520),
                      painter: _Rays(rare),
                    ),
                  ),
                ),
              if (v < .45)
                Transform.translate(
                  offset: Offset(shake, 0),
                  child: Transform.scale(
                    scale: 1 + v * .5,
                    child: ArtView('$apiUrl/art/arena/chest.json', size: 240),
                  ),
                ),
              if (def != null && v >= .45)
                Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, .0012)
                    ..rotateY(
                      (1 - Curves.easeOutBack.transform(turn)) * math.pi / 2,
                    )
                    ..multiply(
                      Matrix4.diagonal3Values(
                        .7 + turn * .3,
                        .7 + turn * .3,
                        1,
                      ),
                    ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: rare.withValues(alpha: .7),
                          blurRadius: 50,
                          spreadRadius: 6,
                        ),
                      ],
                    ),
                    child: ArenaCard(def: def, width: 210, selected: true),
                  ),
                ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.white.withValues(alpha: flash),
                  ),
                ),
              ),
              if (v > .8)
                Positioned(
                  bottom: 70,
                  left: 24,
                  right: 24,
                  child: Opacity(
                    opacity: ((v - .8) / .2).clamp(0.0, 1.0),
                    child: Column(
                      children: [
                        Text(
                          dup
                              ? s('arena.duplicate', {
                                  'n': context.number(
                                    widget.result['shards'] as int? ?? 0,
                                  ),
                                })
                              : s('arena.newCard'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: dup ? const Color(0xFF9FE6FF) : rare,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(s('arena.great')),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Rays extends CustomPainter {
  _Rays(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final paint = Paint()..color = color.withValues(alpha: .35);
    for (var i = 0; i < 16; i++) {
      final a = i * math.pi / 8;
      final p = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(
          c.dx + math.cos(a - .08) * size.width / 2,
          c.dy + math.sin(a - .08) * size.width / 2,
        )
        ..lineTo(
          c.dx + math.cos(a + .08) * size.width / 2,
          c.dy + math.sin(a + .08) * size.width / 2,
        )
        ..close();
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(_Rays old) => old.color != color;
}
