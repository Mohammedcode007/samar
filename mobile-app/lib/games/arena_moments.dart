import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/sounds.dart';
import 'arena.dart';

/// The big moments of a match, over the whole screen for two or three seconds. They never block the game:
/// a tap closes one early, and the next turn can be played behind it.
enum ArenaMomentKind {
  start,
  legendary,
  knockout,
  phoenix,
  frozen,
  victory,
  defeat,
}

abstract final class ArenaMoments {
  static OverlayEntry? _shown;

  static void show(
    BuildContext context,
    ArenaMomentKind kind, {
    String? name,
    String? card,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _shown?.remove();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _Moment(
        kind: kind,
        name: name,
        card: card == null ? null : arenaCards[card],
        onDone: () {
          if (_shown == entry) _shown = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _shown = entry;
    overlay.insert(entry);
    HapticFeedback.heavyImpact();
    ArenaAudio.play(switch (kind) {
      ArenaMomentKind.start => 'start',
      ArenaMomentKind.legendary => 'legendary',
      ArenaMomentKind.knockout => 'fall',
      ArenaMomentKind.phoenix => 'phoenix',
      ArenaMomentKind.frozen => 'freeze',
      ArenaMomentKind.victory => 'victory',
      ArenaMomentKind.defeat => 'defeat',
    });
  }
}

class _Moment extends StatefulWidget {
  const _Moment({
    required this.kind,
    required this.onDone,
    this.name,
    this.card,
  });
  final ArenaMomentKind kind;
  final String? name;
  final ArenaCardDef? card;
  final VoidCallback onDone;
  @override
  State<_Moment> createState() => _MomentState();
}

class _MomentState extends State<_Moment> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: switch (widget.kind) {
        ArenaMomentKind.victory ||
        ArenaMomentKind.legendary ||
        ArenaMomentKind.phoenix => 3400,
        _ => 2500,
      },
    ),
  );

  @override
  void initState() {
    super.initState();
    _t.forward().whenComplete(widget.onDone);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  (Color, Color, String, String) _look(BuildContext context) {
    final s = context.s;
    final name = widget.name ?? '';
    final card = widget.card;
    return switch (widget.kind) {
      ArenaMomentKind.start => (
        const Color(0xFF3D6BFF),
        const Color(0xFFFF2E6E),
        '⚔️',
        s('arena.moment.start'),
      ),
      ArenaMomentKind.legendary => (
        const Color(0xFFFFB443),
        Color(card?.color ?? 0xFFFF6A1F),
        '✨',
        s('arena.moment.legendary', {
          'card': card == null ? '' : (s.arabic ? card.ar : card.en),
        }),
      ),
      ArenaMomentKind.knockout => (
        const Color(0xFFFF2E4D),
        const Color(0xFF2A0008),
        '💀',
        s('arena.moment.knockout', {'name': name}),
      ),
      ArenaMomentKind.phoenix => (
        const Color(0xFFFF6A1F),
        const Color(0xFFFFD24D),
        '🔥',
        s('arena.moment.phoenix', {'name': name}),
      ),
      ArenaMomentKind.frozen => (
        const Color(0xFF7FD8FF),
        const Color(0xFFFFFFFF),
        '❄️',
        s('arena.moment.frozen'),
      ),
      ArenaMomentKind.victory => (
        const Color(0xFFFFD24D),
        const Color(0xFF2CF59B),
        '👑',
        s('arena.moment.victory'),
      ),
      ArenaMomentKind.defeat => (
        const Color(0xFF8A93A8),
        const Color(0xFF3D6BFF),
        '🏁',
        s('arena.moment.defeat', {'name': name}),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (a, b, sign, title) = _look(context);
    final still = context.still;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.onDone,
        child: AnimatedBuilder(
          animation: _t,
          builder: (context, _) {
            final v = _t.value;
            // In fast, hold, out.
            final show = v < .12
                ? v / .12
                : v > .82
                ? (1 - v) / .18
                : 1.0;
            final pop = Curves.elasticOut.transform(math.min(1, v / .35));
            return IgnorePointer(
              ignoring: v > .82,
              child: Opacity(
                opacity: show.clamp(0.0, 1.0),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // A vignette in the moment's color.
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 1.1,
                            colors: [
                              a.withValues(alpha: .28),
                              Colors.black.withValues(alpha: .78),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!still)
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _Particles(widget.kind, v, a, b),
                        ),
                      ),
                    // Light rays behind the middle.
                    if (!still &&
                        widget.kind != ArenaMomentKind.defeat &&
                        widget.kind != ArenaMomentKind.frozen)
                      Transform.rotate(
                        angle: v * 1.4,
                        child: CustomPaint(
                          size: const Size(700, 700),
                          painter: _Rays(a),
                        ),
                      ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.card != null &&
                            widget.kind == ArenaMomentKind.legendary)
                          Transform.scale(
                            scale: .5 + pop * .5,
                            child: Transform.rotate(
                              angle: (1 - pop) * .6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  boxShadow: [
                                    BoxShadow(
                                      color: a.withValues(alpha: .7),
                                      blurRadius: 60,
                                      spreadRadius: 10,
                                    ),
                                  ],
                                ),
                                child: ArenaCard(
                                  def: widget.card!,
                                  width: 200,
                                  selected: true,
                                ),
                              ),
                            ),
                          )
                        else
                          Transform.scale(
                            scale: .3 + pop * .7,
                            child: Text(
                              sign,
                              style: const TextStyle(fontSize: 110),
                            ),
                          ),
                        const SizedBox(height: 18),
                        Transform.translate(
                          offset: Offset(
                            0,
                            (1 -
                                    Curves.easeOutBack.transform(
                                      math.min(1, v / .3),
                                    )) *
                                40,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                                height: 1.25,
                                shadows: [
                                  Shadow(color: a, blurRadius: 24),
                                  Shadow(
                                    color: b.withValues(alpha: .8),
                                    blurRadius: 48,
                                  ),
                                  const Shadow(
                                    color: Colors.black,
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    // Frost creeping in from the edges when I am frozen.
                    if (widget.kind == ArenaMomentKind.frozen)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Colors.white.withValues(
                                  alpha: .5 * show,
                                ),
                                width: 18 * math.min(1, v * 3),
                              ),
                              gradient: RadialGradient(
                                radius: .9,
                                colors: [
                                  Colors.transparent,
                                  const Color(0xFFBDEFFF)
                                      .withValues(alpha: .55),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Confetti for a win, embers for fire, shards for a knockout, snow for ice, sparks for the rest.
class _Particles extends CustomPainter {
  _Particles(this.kind, this.v, this.a, this.b);
  final ArenaMomentKind kind;
  final double v;
  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(kind.index * 31 + 7);
    final paint = Paint();
    final w = size.width, h = size.height;
    final count = kind == ArenaMomentKind.victory ? 120 : 70;
    for (var i = 0; i < count; i++) {
      final x0 = rnd.nextDouble() * w;
      final speed = .5 + rnd.nextDouble();
      final phase = rnd.nextDouble();
      final spin = rnd.nextDouble() * 6;
      final tone = rnd.nextBool() ? a : b;
      switch (kind) {
        case ArenaMomentKind.victory || ArenaMomentKind.start:
          // Confetti falling with a sway.
          final y = -20 + ((v * speed * 1.4 + phase) % 1.2) * (h + 40);
          final x = x0 + math.sin(v * 8 + i) * 24;
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(v * spin * 4);
          paint.color = [
            a,
            b,
            Colors.white,
            const Color(0xFFFF2E8A),
            const Color(0xFF3D6BFF),
          ][i % 5];
          canvas.drawRect(Rect.fromLTWH(-4, -7, 8, 14), paint);
          canvas.restore();
        case ArenaMomentKind.phoenix || ArenaMomentKind.legendary:
          // Embers rising and flickering.
          final y = h + 20 - ((v * speed * 1.2 + phase) % 1.1) * (h + 40);
          final r = 2 + rnd.nextDouble() * 4;
          paint
            ..color = tone.withValues(
              alpha: (.4 + .6 * math.sin(v * 20 + i).abs()).clamp(0, 1),
            )
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
          canvas.drawCircle(Offset(x0 + math.sin(v * 5 + i) * 18, y), r, paint);
        case ArenaMomentKind.knockout:
          // Shards flying out of the middle.
          final ang = rnd.nextDouble() * math.pi * 2;
          final dist =
              Curves.easeOut.transform(v) *
              (200 + rnd.nextDouble() * 300) *
              speed;
          final c = Offset(
            w / 2 + math.cos(ang) * dist,
            h / 2 + math.sin(ang) * dist,
          );
          paint
            ..color = (i.isEven ? a : Colors.white).withValues(
              alpha: (1 - v).clamp(0, 1),
            )
            ..maskFilter = null;
          final p = Path()
            ..moveTo(c.dx, c.dy - 8)
            ..lineTo(c.dx + 5, c.dy + 6)
            ..lineTo(c.dx - 6, c.dy + 4)
            ..close();
          canvas.drawPath(p, paint);
        case ArenaMomentKind.frozen:
          final y = -10 + ((v * speed * .6 + phase) % 1) * (h + 20);
          paint
            ..color = Colors.white.withValues(alpha: .8)
            ..maskFilter = null;
          canvas.drawCircle(
            Offset(x0 + math.sin(v * 3 + i) * 12, y),
            1.5 + rnd.nextDouble() * 2.5,
            paint,
          );
        case ArenaMomentKind.defeat:
          final y = -10 + ((v * speed * .5 + phase) % 1) * (h + 20);
          paint
            ..color = Colors.white.withValues(alpha: .25)
            ..maskFilter = null;
          canvas.drawCircle(Offset(x0, y), 1.5, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Particles old) => old.v != v;
}

class _Rays extends CustomPainter {
  _Rays(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final paint = Paint()..color = color.withValues(alpha: .16);
    for (var i = 0; i < 18; i++) {
      final a = i * math.pi / 9;
      final p = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(
          c.dx + math.cos(a - .06) * size.width / 2,
          c.dy + math.sin(a - .06) * size.width / 2,
        )
        ..lineTo(
          c.dx + math.cos(a + .06) * size.width / 2,
          c.dy + math.sin(a + .06) * size.width / 2,
        )
        ..close();
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(_Rays old) => old.color != color;
}

/// Shown under the result of an arena match that I watched live: the win or the loss, once.
class ArenaFinale extends StatefulWidget {
  const ArenaFinale({
    super.key,
    required this.gameId,
    required this.winnerId,
    required this.winnerName,
    required this.myId,
    required this.playing,
    required this.child,
  });
  final String gameId, myId;
  final String? winnerId, winnerName;
  final bool playing;
  final Widget child;
  @override
  State<ArenaFinale> createState() => _ArenaFinaleState();
}

class _ArenaFinaleState extends State<ArenaFinale> {
  static final _done = <String>{};
  @override
  void initState() {
    super.initState();
    if (!arenaSeenLive.contains(widget.gameId) || _done.contains(widget.gameId))
      return;
    _done.add(widget.gameId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.winnerId == widget.myId) {
        ArenaMoments.show(context, ArenaMomentKind.victory);
      } else if (widget.playing) {
        ArenaMoments.show(
          context,
          ArenaMomentKind.defeat,
          name: widget.winnerName,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Matches seen running on this phone: only those get the finale (an old result opened later does not).
final arenaSeenLive = <String>{};

/// The sound of a card, by what it does.
String arenaSoundOf(String kind) => switch (kind) {
  'hit' || 'double' => 'hit',
  'pierce' => 'pierce',
  'shield' => 'shield',
  'heal' => 'heal',
  'poison' => 'poison',
  'freeze' => 'freeze',
  'reflect' => 'reflect',
  'storm' => 'storm',
  'steal' => 'steal',
  'focus' => 'focus',
  'phoenix' => 'phoenix',
  'drain' => 'drain',
  _ => 'play',
};

Widget arenaSoundButton(BuildContext context, bool on, VoidCallback onTap) =>
    IconButton(
      tooltip: context.s(on ? 'arena.soundOff' : 'arena.soundOn'),
      visualDensity: VisualDensity.compact,
      icon: Icon(
        on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
        color: Colors.white70,
        size: 20,
      ),
      onPressed: onTap,
    );
