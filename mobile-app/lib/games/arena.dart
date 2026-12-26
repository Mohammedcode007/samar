import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/sounds.dart';
import 'arena_moments.dart';
import '../shared/widgets.dart';
import 'game_views.dart';
import 'games_state.dart';

/// «ساحة سمر»: the card game of the rooms. The same cards as the server (rules/arena-cards.js), so a
/// hand can be drawn before anything else loads.
class ArenaCardDef {
  const ArenaCardDef(
    this.key,
    this.ar,
    this.en,
    this.rarity,
    this.kind,
    this.value,
    this.color,
    this.type,
  );
  final String key, ar, en, rarity, kind, type;
  final int value, color;
  int valueAt(int level) =>
      (value * (1 + .15 * (level.clamp(1, 5) - 1))).round();
  String get art => '$apiUrl/art/arena/$key.json';
  bool get aimed => const {
    'hit',
    'pierce',
    'poison',
    'double',
    'freeze',
    'steal',
    'focus',
    'drain',
  }.contains(kind);
}

const arenaCards = <String, ArenaCardDef>{
  'sapphire_blade': ArenaCardDef(
    'sapphire_blade',
    'نصل الياقوت',
    'Sapphire Blade',
    'common',
    'hit',
    6,
    0xFF3D6BFF,
    'blade',
  ),
  'spark_dagger': ArenaCardDef(
    'spark_dagger',
    'خنجر الشرارة',
    'Spark Dagger',
    'common',
    'pierce',
    4,
    0xFFFFC23D,
    'blade',
  ),
  'frost_shield': ArenaCardDef(
    'frost_shield',
    'درع الصقيع',
    'Frost Shield',
    'common',
    'shield',
    6,
    0xFF7FD8FF,
    'shield',
  ),
  'owl_eye': ArenaCardDef(
    'owl_eye',
    'عين البومة',
    'Owl Eye',
    'common',
    'focus',
    2,
    0xFFC9A3FF,
    'charm',
  ),
  'dew_flower': ArenaCardDef(
    'dew_flower',
    'زهرة الندى',
    'Dew Flower',
    'common',
    'heal',
    5,
    0xFF5BE3A8,
    'charm',
  ),
  'emerald_wings': ArenaCardDef(
    'emerald_wings',
    'فراشة الزمرد',
    'Emerald Wings',
    'rare',
    'poison',
    2,
    0xFF19E07A,
    'blade',
  ),
  'dragon_crest': ArenaCardDef(
    'dragon_crest',
    'شعار التنين',
    'Dragon Crest',
    'rare',
    'shield',
    10,
    0xFFFF7A2F,
    'sticker',
  ),
  'moon_mirror': ArenaCardDef(
    'moon_mirror',
    'مرآة القمر',
    'Moon Mirror',
    'rare',
    'reflect',
    0,
    0xFFB8C7FF,
    'charm',
  ),
  'void_magnet': ArenaCardDef(
    'void_magnet',
    'مغناطيس الفراغ',
    'Void Magnet',
    'rare',
    'steal',
    2,
    0xFFFF3D6E,
    'charm',
  ),
  'storm_rifle': ArenaCardDef(
    'storm_rifle',
    'بندقية العاصفة',
    'Storm Rifle',
    'epic',
    'double',
    4,
    0xFFFF2E4D,
    'rifle',
  ),
  'sun_crown': ArenaCardDef(
    'sun_crown',
    'تاج الشمس',
    'Sun Crown',
    'epic',
    'heal',
    9,
    0xFFFFD24D,
    'crown',
  ),
  'sand_clock': ArenaCardDef(
    'sand_clock',
    'ساعة الرمل',
    'Sand Clock',
    'epic',
    'freeze',
    2,
    0xFFE8B26A,
    'charm',
  ),
  'ember_meteor': ArenaCardDef(
    'ember_meteor',
    'نيزك الجمر',
    'Ember Meteor',
    'legendary',
    'storm',
    5,
    0xFFFF6A1F,
    'charm',
  ),
  // More cards (v7.11.1).
  'vampire_fang': ArenaCardDef(
    'vampire_fang',
    'ناب مصاص الدماء',
    'Vampire Fang',
    'rare',
    'drain',
    4,
    0xFFE0244A,
    'beast',
  ),
  'thunder_hammer': ArenaCardDef(
    'thunder_hammer',
    'مطرقة الرعد',
    'Thunder Hammer',
    'epic',
    'hit',
    10,
    0xFFFFD83D,
    'weapon',
  ),
  'crystal_wall': ArenaCardDef(
    'crystal_wall',
    'جدار الكريستال',
    'Crystal Wall',
    'epic',
    'shield',
    15,
    0xFF7AE7FF,
    'shield',
  ),
  'lotus_spring': ArenaCardDef(
    'lotus_spring',
    'ينبوع اللوتس',
    'Lotus Spring',
    'rare',
    'heal',
    7,
    0xFFFF8FC8,
    'charm',
  ),
  'ninja_star': ArenaCardDef(
    'ninja_star',
    'نجمة النينجا',
    'Ninja Star',
    'common',
    'double',
    2,
    0xFF9AA8C8,
    'weapon',
  ),
  'venom_snake': ArenaCardDef(
    'venom_snake',
    'أفعى السم',
    'Venom Snake',
    'epic',
    'poison',
    3,
    0xFF7BE33A,
    'beast',
  ),
  'ice_dragon': ArenaCardDef(
    'ice_dragon',
    'تنين الجليد',
    'Ice Dragon',
    'legendary',
    'freeze',
    6,
    0xFF5CC8FF,
    'beast',
  ),
  'golden_scarab': ArenaCardDef(
    'golden_scarab',
    'جعران الذهب',
    'Golden Scarab',
    'rare',
    'steal',
    3,
    0xFF2BE0C8,
    'beast',
  ),
  'wind_fan': ArenaCardDef(
    'wind_fan',
    'مروحة الريح',
    'Wind Fan',
    'common',
    'pierce',
    3,
    0xFFA3F0D8,
    'relic',
  ),
  'star_wand': ArenaCardDef(
    'star_wand',
    'عصا النجوم',
    'Star Wand',
    'epic',
    'focus',
    4,
    0xFFC07BFF,
    'relic',
  ),
  'cosmic_bow': ArenaCardDef(
    'cosmic_bow',
    'قوس الكون',
    'Cosmic Bow',
    'legendary',
    'pierce',
    9,
    0xFF6B5BFF,
    'weapon',
  ),
  'royal_chalice': ArenaCardDef(
    'royal_chalice',
    'كأس الملوك',
    'Royal Chalice',
    'legendary',
    'drain',
    6,
    0xFFE03A5E,
    'relic',
  ),
  'phoenix_heart': ArenaCardDef(
    'phoenix_heart',
    'قلب العنقاء',
    'Phoenix Heart',
    'legendary',
    'phoenix',
    4,
    0xFFFF3B30,
    'charm',
  ),
};

const arenaRarity = {
  'common': Color(0xFF9AA4B8),
  'rare': Color(0xFF4FA3FF),
  'epic': Color(0xFFB26BFF),
  'legendary': Color(0xFFFFB443),
};
const arenaNavy = Color(0xFF121826), arenaDeep = Color(0xFF0B101B);

/// What a card does, in a few words, with its number at this level.
String arenaPower(BuildContext context, ArenaCardDef d, int level) =>
    context.s('arena.kind.${d.kind}', {
      'n': context.number(d.valueAt(level)),
      'm': context.number(d.valueAt(level) * 3),
    });

/// One card, drawn like the shop cards of the mockup: the kind on top, the moving art in a glow, the
/// name, what it does, a coin line and a level bar. [selected] gets the bright edge and lifts.
class ArenaCard extends StatelessWidget {
  const ArenaCard({
    super.key,
    required this.def,
    this.level = 1,
    this.width = 150,
    this.selected = false,
    this.owned = true,
    this.price,
    this.footer,
    this.onTap,
    this.moving = true,
  });
  final ArenaCardDef def;
  final int level;
  final double width;
  final bool selected, owned, moving;
  final int? price;
  final String? footer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final tone = Color(def.color);
    final rare = arenaRarity[def.rarity]!;
    final h = width * 1.42;
    final small = width < 120;
    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      width: width,
      height: h,
      transform: Matrix4.translationValues(0, selected ? -10 : 0, 0),
      padding: EdgeInsets.all(selected ? 2 : 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(width * .11),
        gradient: selected
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF2CF59B),
                  Color(0xFF3D6BFF),
                  Color(0xFFFF2E8A),
                ],
              )
            : LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: .08),
                  Colors.white.withValues(alpha: .03),
                ],
              ),
        boxShadow: [
          if (selected)
            BoxShadow(
              color: tone.withValues(alpha: .55),
              blurRadius: 22,
              spreadRadius: 1,
            ),
          BoxShadow(
            color: Colors.black.withValues(alpha: .4),
            blurRadius: 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(width * .1),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [arenaNavy, arenaDeep],
            ),
          ),
          child: Stack(
            children: [
              // The color of the card, glowing behind its art.
              Positioned(
                top: h * .12,
                left: width * .05,
                right: width * .05,
                height: h * .5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [
                        tone.withValues(alpha: owned ? .38 : .14),
                        tone.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  width * .07,
                  width * .06,
                  width * .07,
                  width * .06,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          '★ ',
                          style: TextStyle(
                            color: rare,
                            fontSize: small ? 7 : 9,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            s('arena.type.${def.type}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: small ? 7.5 : 9.5,
                            ),
                          ),
                        ),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: rare,
                            boxShadow: [BoxShadow(color: rare, blurRadius: 6)],
                          ),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          s('arena.rarity.${def.rarity}'),
                          style: TextStyle(
                            color: rare,
                            fontSize: small ? 7 : 9,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Expanded(
                      child: Center(
                        child: Opacity(
                          opacity: owned ? 1 : .55,
                          child: ArtView(
                            def.art,
                            size: width * .72,
                            moving: moving && owned,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      s.arabic ? def.ar : def.en,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: small ? 10 : 13,
                      ),
                    ),
                    Text(
                      footer ?? arenaPower(context, def, level),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: small ? 8 : 10,
                      ),
                    ),
                    SizedBox(height: width * .04),
                    Row(
                      children: [
                        Container(
                          width: small ? 10 : 13,
                          height: small ? 10 : 13,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: SamarColors.gold,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          price != null
                              ? context.number(price!)
                              : s('arena.levelN', {'n': context.number(level)}),
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: small ? 9 : 12,
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.bolt_rounded,
                          size: small ? 10 : 13,
                          color: tone,
                        ),
                      ],
                    ),
                    SizedBox(height: width * .04),
                    // The level as a bar in the card's color.
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 3,
                        child: Row(
                          children: [
                            for (var i = 1; i <= 5; i++)
                              Expanded(
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  color: owned && i <= level
                                      ? tone
                                      : Colors.white12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!owned)
                PositionedDirectional(
                  top: h * .4,
                  start: 0,
                  end: 0,
                  child: const Icon(Icons.lock_rounded, color: Colors.white70),
                ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: s.arabic ? def.ar : def.en,
      child: GestureDetector(onTap: onTap, child: card),
    );
  }
}

/// A running match: rivals on top, the last card played in the middle with its effects, my life and my
/// three cards below. Tap a card, then a rival when the card aims, then play.
class ArenaView extends StatefulWidget {
  const ArenaView(this.game, this.myId, this.play, this.room, {super.key});
  final Game game;
  final String myId;
  final Play play;
  final double room;
  @override
  State<ArenaView> createState() => _ArenaViewState();
}

class _ArenaViewState extends State<ArenaView> with TickerProviderStateMixin {
  int? _card;
  String? _target;
  late final AnimationController _hit = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  Game get game => widget.game;
  List<Json> get _players => mapList(game.view['players'], (p) => p);

  static final _started = <String>{};

  @override
  void initState() {
    super.initState();
    _hit.value = 1;
    if (!game.live) return;
    arenaSeenLive.add(game.id);
    // The opening of a match, once, for those who are there when it begins.
    if (game.last?['kind'] == 'go' && _started.add(game.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ArenaMoments.show(context, ArenaMomentKind.start);
      });
    }
  }

  String _nameAt(int seat) {
    final p = _players.elementAtOrNull(seat);
    return game.name(p?['user'] as String?);
  }

  /// The sound of what just happened, and a full-screen moment for the big ones.
  void _react() {
    final last = game.last;
    final me = _players.indexWhere((p) => p['user'] == widget.myId);
    final def = arenaCards[last?['card']];
    final fx = mapList(last?['fx'], (f) => f);
    final fall = fx.where((f) => f['kind'] == 'fall').firstOrNull;
    final rise = fx.where((f) => f['kind'] == 'rise').firstOrNull;
    final frozenMe = fx.any((f) => f['kind'] == 'frozen' && f['seat'] == me);
    if (fall != null) {
      final seat = fall['seat'] as int? ?? -1;
      ArenaMoments.show(
        context,
        ArenaMomentKind.knockout,
        name: seat == me ? context.s('arena.you') : _nameAt(seat),
      );
    } else if (rise != null) {
      ArenaMoments.show(
        context,
        ArenaMomentKind.phoenix,
        name: _nameAt(rise['seat'] as int? ?? -1),
      );
    } else if (def?.rarity == 'legendary') {
      ArenaMoments.show(context, ArenaMomentKind.legendary, card: def!.key);
    } else if (frozenMe) {
      ArenaMoments.show(context, ArenaMomentKind.frozen);
    } else {
      ArenaAudio.play(arenaSoundOf(def?.kind ?? ''));
      if (fx.any((f) => f['kind'] == 'reflect')) {
        Future.delayed(
          const Duration(milliseconds: 250),
          () => ArenaAudio.play('reflect'),
        );
      }
    }
  }

  @override
  void didUpdateWidget(ArenaView old) {
    super.didUpdateWidget(old);
    if (game.live) arenaSeenLive.add(game.id);
    final turnNow = game.view['turn'] as int? ?? 0;
    final meAt = _players.indexWhere((p) => p['user'] == widget.myId);
    if (game.live &&
        meAt >= 0 &&
        turnNow == meAt &&
        (old.game.view['turn'] as int? ?? -1) != turnNow) {
      Future.delayed(
        const Duration(milliseconds: 700),
        () => ArenaAudio.play('turn', volume: .6),
      );
    }
    if (old.game.move != game.move && game.last?['kind'] == 'play') {
      _react();
      if (!context.still) _hit.forward(from: 0);
      final me = _players.indexWhere((p) => p['user'] == widget.myId);
      final fx = mapList(game.last?['fx'], (f) => f);
      if (fx.any(
        (f) =>
            f['seat'] == me &&
            f['kind'] == 'damage' &&
            (f['amount'] as int? ?? 0) > 0,
      )) {
        HapticFeedback.mediumImpact();
        if (!context.still) _shake.forward(from: 0);
      } else {
        HapticFeedback.selectionClick();
      }
      _card = null;
      _target = null;
    }
  }

  @override
  void dispose() {
    _hit.dispose();
    _shake.dispose();
    super.dispose();
  }

  List<Json> get _hand => mapList(game.mine?['hand'], (c) => c);

  Future<void> _go() async {
    final pick = _hand.where((c) => c['id'] == _card).firstOrNull;
    if (pick == null) return;
    final def = arenaCards[pick['key']];
    var target = _target;
    final rivals = _players
        .where((p) => p['user'] != widget.myId && p['out'] != true)
        .toList();
    if (def?.aimed == true && target == null && rivals.length == 1)
      target = rivals.first['user'] as String;
    if (def?.aimed == true && target == null) return;
    ArenaAudio.play('play', volume: .7);
    await widget.play({
      'type': 'play',
      'choice': _card,
      if (target != null) 'target': target,
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final players = _players;
    final turn = game.view['turn'] as int? ?? 0;
    final meAt = players.indexWhere((p) => p['user'] == widget.myId);
    final myTurn = game.live && meAt >= 0 && turn == meAt;
    final rivals = [
      for (final (i, p) in players.indexed)
        if (i != meAt) (i, p),
    ];
    final pick = _hand.where((c) => c['id'] == _card).firstOrNull;
    final pickDef = pick == null ? null : arenaCards[pick['key']];
    final needsTarget =
        pickDef?.aimed == true &&
        rivals.where((r) => r.$2['out'] != true).length > 1;
    final width = MediaQuery.sizeOf(context).width;
    final handW = math.min(118.0, (width - 48) / 3);
    final last = game.last?['kind'] == 'play' ? game.last : null;
    return AnimatedBuilder(
      animation: _shake,
      builder: (context, child) => Transform.translate(
        offset: Offset(
          math.sin(_shake.value * math.pi * 7) * 8 * (1 - _shake.value),
          0,
        ),
        child: child,
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF16203A), Color(0xFF0B0F1C)],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: .06)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  s('arena.round', {
                    'n': context.number(game.view['round'] as int? ?? 1),
                    'of': context.number(game.view['rounds'] as int? ?? 12),
                  }),
                  style: const TextStyle(color: Colors.white60, fontSize: 11),
                ),
                const Spacer(),
                Consumer(
                  builder: (context, ref, _) {
                    final on = ref.watch(gameSoundsProvider);
                    ArenaAudio.on = on;
                    return arenaSoundButton(
                      context,
                      on,
                      () => ref.read(gameSoundsProvider.notifier).set(!on),
                    );
                  },
                ),
                if (game.live) TurnClock(game, total: 25, size: 36),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, p) in rivals)
                  _Fighter(
                    player: p,
                    user: game.people[p['user']],
                    name: game.name(p['user'] as String?),
                    active: game.live && turn == i,
                    aimed: _target == p['user'],
                    aimable: myTurn && needsTarget && p['out'] != true,
                    fx: last == null
                        ? const []
                        : mapList(
                            last['fx'],
                            (f) => f,
                          ).where((f) => f['seat'] == i).toList(),
                    move: game.move,
                    onTap: () {
                      ArenaAudio.play('pick', volume: .6);
                      setState(() => _target = p['user'] as String);
                    },
                  ),
              ],
            ),
            SizedBox(
              height: 150,
              child: last == null
                  ? Center(
                      child: Text(
                        myTurn
                            ? s('arena.yourTurn')
                            : s('arena.waiting', {
                                'name': game.name(
                                  players.elementAtOrNull(turn)?['user']
                                      as String?,
                                ),
                              }),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : _Stage(last: last, game: game, players: players, t: _hit),
            ),
            if (meAt >= 0) ...[
              _Fighter(
                player: players[meAt],
                user: game.people[widget.myId],
                name: s('you'),
                active: myTurn,
                wide: true,
                fx: last == null
                    ? const []
                    : mapList(
                        last['fx'],
                        (f) => f,
                      ).where((f) => f['seat'] == meAt).toList(),
                move: game.move,
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final (k, c) in _hand.indexed)
                    if (arenaCards[c['key']] case final def?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Transform.rotate(
                          angle: (k - (_hand.length - 1) / 2) * .06,
                          child: ArenaCard(
                            def: def,
                            level: c['level'] as int? ?? 1,
                            width: handW,
                            selected: c['id'] == _card,
                            moving: c['id'] == _card,
                            onTap: myTurn
                                ? () {
                                    ArenaAudio.play('pick', volume: .7);
                                    setState(() => _card = c['id'] as int);
                                  }
                                : null,
                          ),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 10),
              if (myTurn)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: pick == null
                      ? Text(
                          s('arena.pickCard'),
                          key: const ValueKey('pick'),
                          style: const TextStyle(color: Colors.white70),
                        )
                      : needsTarget && _target == null
                      ? Text(
                          s('arena.pickTarget'),
                          key: const ValueKey('aim'),
                          style: const TextStyle(
                            color: Color(0xFFFFC23D),
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : _PlayButton(
                          key: const ValueKey('go'),
                          label: s('arena.play'),
                          onTap: _go,
                        ),
                ),
            ] else
              Text(
                s('arena.watching'),
                style: const TextStyle(color: Colors.white54),
              ),
          ],
        ),
      ),
    );
  }
}

/// A player: picture, name, a life bar that slides, shield and the states on them; numbers float up on hits.
class _Fighter extends StatelessWidget {
  const _Fighter({
    required this.player,
    required this.user,
    required this.name,
    required this.active,
    required this.fx,
    required this.move,
    this.aimed = false,
    this.aimable = false,
    this.wide = false,
    this.onTap,
  });
  final Json player;
  final UserCard? user;
  final String name;
  final bool active, aimed, aimable, wide;
  final List<Json> fx;
  final int move;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hp = player['hp'] as int? ?? 0, max = player['max'] as int? ?? 40;
    final shield = player['shield'] as int? ?? 0;
    final out = player['out'] == true;
    final part = (hp / max).clamp(0.0, 1.0);
    final barColor = Color.lerp(
      const Color(0xFFFF3B4E),
      const Color(0xFF2CF59B),
      part,
    )!;
    final states = [
      if (shield > 0) ('🛡', '$shield'),
      if ((player['poison'] as int? ?? 0) > 0) ('☠', '${player['poison']}'),
      if (player['frozen'] == true) ('❄', ''),
      if (player['reflect'] == true) ('🪞', ''),
      if (player['focus'] == true) ('👁', ''),
      if (player['phoenix'] == true) ('🔥', ''),
    ];
    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: wide ? double.infinity : 150,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: aimed ? .14 : .05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: aimed
              ? const Color(0xFFFFC23D)
              : active
              ? const Color(0xFF2CF59B)
              : aimable
              ? Colors.white38
              : Colors.white10,
          width: aimed || active ? 1.8 : 1,
        ),
        boxShadow: [
          if (active) const BoxShadow(color: Color(0x552CF59B), blurRadius: 16),
        ],
      ),
      child: Opacity(
        opacity: out ? .35 : 1,
        child: Row(
          children: [
            user == null
                ? const SizedBox.square(dimension: 34)
                : Avatar.of(user!, size: 34),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        out ? '💀' : '$hp',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      children: [
                        Container(height: 7, color: Colors.white12),
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: part),
                          duration: const Duration(milliseconds: 600),
                          curve: Curves.easeOutCubic,
                          builder: (_, v, __) => FractionallySizedBox(
                            widthFactor: v,
                            child: Container(
                              height: 7,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    barColor.withValues(alpha: .7),
                                    barColor,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (shield > 0)
                          FractionallySizedBox(
                            widthFactor: (shield / max).clamp(0.0, 1.0),
                            child: Container(
                              height: 7,
                              color: const Color(0xAA7FD8FF),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (states.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        states.map((e) => '${e.$1}${e.$2}').join(' '),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return GestureDetector(
      onTap: aimable ? onTap : null,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          body,
          for (final (k, f) in fx.indexed)
            _FloatingNumber(key: ValueKey('$move-$k'), fx: f, index: k),
        ],
      ),
    );
  }
}

/// −6, +5, 🛡6, ❄… rising and fading over a player after a card.
class _FloatingNumber extends StatelessWidget {
  const _FloatingNumber({super.key, required this.fx, required this.index});
  final Json fx;
  final int index;
  @override
  Widget build(BuildContext context) {
    final n = fx['amount'] as int? ?? 0;
    final (text, color) = switch (fx['kind']) {
      'damage' => (n > 0 ? '−$n' : '🛡', const Color(0xFFFF4D5E)),
      'poison' => ('☠ −$n', const Color(0xFF19E07A)),
      'heal' => ('+$n', const Color(0xFF2CF59B)),
      'shield' => ('🛡 +$n', const Color(0xFF7FD8FF)),
      'frozen' => ('❄', const Color(0xFF9FE6FF)),
      'reflect' || 'reflect_on' => ('🪞', const Color(0xFFB8C7FF)),
      'stolen' => ('🧲', const Color(0xFFFF3D6E)),
      'focus' => ('👁 ×2', const Color(0xFFC9A3FF)),
      'phoenix' => ('🔥', const Color(0xFFFF6A1F)),
      'rise' => ('🔥 +$n', const Color(0xFFFFB443)),
      'fall' => ('💀', Colors.white),
      'poisoned' => ('☠', const Color(0xFF19E07A)),
      _ => ('', Colors.white),
    };
    if (text.isEmpty) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: Duration(milliseconds: 1300 + index * 150),
          curve: Curves.easeOutCubic,
          builder: (_, v, __) {
            final shown = (v * (1 + index * .12) - index * .12).clamp(0.0, 1.0);
            return Align(
              alignment: Alignment(.55 - index * .3, -.2 - shown * 1.6),
              child: Opacity(
                opacity: shown < .75 ? 1 : (1 - shown) * 4,
                child: Transform.scale(
                  scale:
                      .6 +
                      Curves.elasticOut.transform(math.min(1, shown * 2.4)) *
                          .7,
                  child: Text(
                    text,
                    style: TextStyle(
                      color: color,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      shadows: const [
                        Shadow(color: Colors.black, blurRadius: 6),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The card just played, flying in big with a burst of its color, rings and sparks.
class _Stage extends StatelessWidget {
  const _Stage({
    required this.last,
    required this.game,
    required this.players,
    required this.t,
  });
  final Json last;
  final Game game;
  final List<Json> players;
  final Animation<double> t;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final def = arenaCards[last['card']];
    if (def == null) return const SizedBox.shrink();
    final tone = Color(def.color);
    final seat = last['seat'] as int? ?? 0;
    final target = last['target'] as int? ?? seat;
    final who = game.name(players.elementAtOrNull(seat)?['user'] as String?);
    final whom = target == seat
        ? null
        : game.name(players.elementAtOrNull(target)?['user'] as String?);
    return AnimatedBuilder(
      animation: t,
      builder: (context, _) {
        final v = t.value;
        final enter = Curves.easeOutBack.transform(math.min(1, v * 2.2));
        final burst = Curves.easeOut.transform(
          ((v - .25) / .75).clamp(0.0, 1.0),
        );
        return Stack(
          alignment: Alignment.center,
          children: [
            // Rings of light that open after the card lands.
            for (var k = 0; k < 3; k++)
              Opacity(
                opacity: ((1 - burst) * (1 - k * .25)).clamp(0.0, 1.0),
                child: Container(
                  width: 40 + burst * (180 + k * 50),
                  height: 40 + burst * (180 + k * 50),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: tone, width: 3 - k * .8),
                  ),
                ),
              ),
            Opacity(
              opacity: (1 - burst * .6).clamp(0.0, 1.0),
              child: Container(
                width: 170,
                height: 170,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      tone.withValues(alpha: .45),
                      tone.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
            // Sparks thrown out of the middle.
            for (var k = 0; k < 10; k++)
              Transform.translate(
                offset: Offset.fromDirection(
                  k * math.pi / 5 + .3,
                  burst * (70 + (k % 3) * 18),
                ),
                child: Opacity(
                  opacity: (1 - burst).clamp(0.0, 1.0),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: k.isEven ? tone : Colors.white,
                    ),
                  ),
                ),
              ),
            Transform.translate(
              offset: Offset(0, (1 - enter) * 60),
              child: Transform.rotate(
                angle: (1 - enter) * -.5,
                child: Transform.scale(
                  scale: .4 + enter * .6,
                  child: Opacity(
                    opacity: math.min(1, v * 4),
                    child: ArenaCard(
                      def: def,
                      level: last['level'] as int? ?? 1,
                      width: 82,
                      selected: true,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              child: Opacity(
                opacity: math.min(1, v * 3),
                child: Text(
                  whom == null
                      ? s('arena.played', {
                          'who': who,
                          'card': s.arabic ? def.ar : def.en,
                        })
                      : s('arena.playedOn', {
                          'who': who,
                          'card': s.arabic ? def.ar : def.en,
                          'whom': whom,
                        }),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({super.key, required this.label, required this.onTap});
  final String label;
  final Future<void> Function() onTap;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(30),
      gradient: const LinearGradient(
        colors: [Color(0xFFFF2E6E), Color(0xFFFF6A3D)],
      ),
      boxShadow: const [BoxShadow(color: Color(0x66FF2E6E), blurRadius: 16)],
    ),
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 11),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              letterSpacing: .5,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The little moving picture of the arena in the list of games: three cards fanning in and out.
void paintArenaPreview(FxCanvas c, double m, double t) {
  for (var i = 0; i < 3; i++) {
    final a = (i - 1) * (.32 + math.sin(t * 2) * .08);
    c.box(
      m + (i - 1) * 14.0,
      m + 4,
      20.0,
      28.0,
      4.0,
      a,
      [0x3D6BFF, 0x19E07A, 0xFF2E4D][i],
      1.0,
    );
  }
}
