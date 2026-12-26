import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lottie/lottie.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';
import '../fx/sounds.dart';
import '../shared/widgets.dart';

/// The balance always comes from the server, and again after every change.
final walletProvider = FutureProvider<Json>((ref) async {
  if (ref.watch(myIdProvider).isEmpty) return const {'balance': 0};
  listenLive(ref, (e) {
    if (e.name == 'wallet:update') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  return asJson(await ref.read(apiProvider).get('/wallet'));
});

final giftsProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) async => mapList(await ref.read(apiProvider).get('/gifts'), (j) => j),
);

Color rarityColor(String? rarity) => switch (rarity) {
  'uncommon' => const Color(0xFF4E9F6B),
  'rare' => const Color(0xFF4A86C5),
  'epic' => const Color(0xFFB0568F),
  'legendary' => const Color(0xFFE08A1E),
  'mythic' => const Color(0xFFE0445C),
  _ => const Color(0xFF7D918A),
};

class GiftIcon extends StatelessWidget {
  const GiftIcon(this.gift, {super.key, this.size = 44, this.animate = false});
  final Json gift;
  final double size;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final animation = gift['animationUrl'] as String? ?? '';
    final image = gift['imageUrl'] as String? ?? '';
    final emoji = Text(
      gift['icon'] as String? ?? '🎁',
      textScaler: TextScaler.noScaling,
      style: TextStyle(fontSize: size * .8, height: 1.2),
    );
    if (animate && animation.isNotEmpty && !context.still) {
      return Lottie.network(
        animation,
        width: size,
        height: size,
        errorBuilder: (_, __, ___) => emoji,
      );
    }
    return image.isEmpty
        ? emoji
        : Image.network(
            image,
            width: size,
            height: size,
            errorBuilder: (_, __, ___) => emoji,
          );
  }
}

/// A gift with its own moving picture (a WebP, GIF or Lottie uploaded in the dashboard), not only an emoji.
bool hasArt(Json gift) =>
    (gift['animationUrl'] as String? ?? '').isNotEmpty ||
    (gift['imageUrl'] as String? ?? '').isNotEmpty;

/// The gift's own moving picture, filling its box; its emoji if the picture cannot load.
Widget giftArt(Json gift) {
  final animation = gift['animationUrl'] as String? ?? '';
  final image = gift['imageUrl'] as String? ?? '';
  final emoji = FittedBox(
    child: Text(
      gift['icon'] as String? ?? '🎁',
      textScaler: TextScaler.noScaling,
      style: const TextStyle(fontSize: 80, height: 1.2),
    ),
  );
  if (animation.isNotEmpty) {
    return Lottie.network(
      animation,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => emoji,
    );
  }
  if (image.isEmpty) return emoji;
  return Image.network(
    image,
    fit: BoxFit.contain,
    gaplessPlayback: true,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, __, ___) => emoji,
  );
}

/// Starts loading the moving pictures of the gifts, so they are ready when one is sent.
void warmGiftArt(BuildContext context, List<Json> gifts) {
  for (final g in gifts) {
    final image = g['imageUrl'] as String? ?? '';
    if (image.isNotEmpty) precacheImage(NetworkImage(image), context).ignore();
  }
}

/// Plays a gift over the whole screen, as the room would show it, for trying it before buying.
void tryGift(BuildContext context, Json gift) {
  final effect = gift['effect'] as String? ?? 'sparkle';
  if (context.still) return;
  if (gift['plain'] != true && !(actors.containsKey(effect) && hasArt(gift))) {
    playFx(context, effect, seconds: giftSeconds(effect, gift['seconds']));
    return;
  }
  final overlay = Overlay.of(context, rootOverlay: true);
  late final OverlayEntry entry;
  final seconds = giftSeconds(effect, gift['seconds']);
  entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: gift['plain'] == true
          ? PlainGift(
              art: giftArt(gift),
              seconds: seconds,
              display: gift['display'],
              onDone: () => entry.remove(),
            )
          : GiftStage(
              effect,
              art: giftArt(gift),
              seconds: seconds,
              facesRight: gift['faces'] == 'right',
              scale: giftScale(gift['display']),
              onDone: () => entry.remove(),
            ),
    ),
  );
  overlay.insert(entry);
}

/// A gift in the list that moves with its price: an animal runs or hops on the spot, a car shakes,
/// a bird floats; a precious gift glows and has sparks going around it. 🔊 marks a gift with a sound.
class MovingGift extends StatelessWidget {
  const MovingGift(
    this.gift, {
    super.key,
    required this.clock,
    this.phase = 0,
    this.size = 44,
  });
  final Json gift;

  /// Goes from 0 to 1 in a minute, again and again.
  final Animation<double> clock;
  final double phase;
  final double size;

  @override
  Widget build(BuildContext context) {
    final price = gift['price'] as int? ?? 0;
    final effect = gift['effect'] as String?;
    final rgb = rarityColor(gift['rarity'] as String?).toARGB32() & 0xFFFFFF;
    final art = hasArt(gift);
    final icon = GiftIcon(gift, size: size, animate: art);
    final still = context.still;
    return SizedBox.square(
      dimension: size + 14,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (giftTier(price) >= 2)
            Positioned.fill(
              child: CustomPaint(
                painter: FxClockPainter(
                  still ? AlwaysStoppedAnimation(.04) : clock,
                  60,
                  (c, box, t) =>
                      paintGiftAura(c, box.width, box.height, price, rgb, t),
                  offset: phase,
                ),
              ),
            ),
          if (still)
            icon
          else
            AnimatedBuilder(
              animation: clock,
              child: icon,
              builder: (_, child) {
                final m = giftMotion(effect, price, clock.value * 60 + phase);
                // A real animation moves its own legs: here it only sways a little.
                final k = art ? .3 : 1.0;
                return Transform.translate(
                  offset: Offset(m.dx * k, m.dy * k),
                  child: Transform.rotate(
                    angle: m.angle * k,
                    child: Transform.scale(scale: m.scale, child: child),
                  ),
                );
              },
            ),
          if (giftSound(effect, gift['sound'] as String?).isNotEmpty ||
              (gift['soundUrl'] as String? ?? '').isNotEmpty)
            PositionedDirectional(
              top: 0,
              end: 0,
              child: Icon(
                Icons.volume_up_rounded,
                size: 13,
                color: context.colors.accent,
              ),
            ),
        ],
      ),
    );
  }
}

/// The target that means "everyone on a microphone now" in a room.
const allMics = '*mics*';

Future<void> showGifts(
  BuildContext context, {
  required String toId,
  required String toName,
  String place = 'profile',
  String? placeId,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _GiftSheet(toId, toName, place, placeId),
);

class _GiftSheet extends ConsumerStatefulWidget {
  const _GiftSheet(this.toId, this.toName, this.place, this.placeId);
  final String toId, toName, place;
  final String? placeId;
  @override
  ConsumerState<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends ConsumerState<_GiftSheet>
    with SingleTickerProviderStateMixin {
  /// One clock for every moving gift in the list.
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _clock.repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  Json? _gift;
  int _quantity = 1;
  String? _kind;
  String? _error;

  /// One key per choice: if the answer is lost, pressing again cannot charge twice.
  String _key = newClientId();

  void _choose({Json? gift, int? quantity}) => setState(() {
    _gift = gift ?? _gift;
    _quantity = quantity ?? _quantity;
    _key = newClientId();
    _error = null;
  });

  /// Sent in a row from this sheet: the room counts them up as a combo.
  int _sent = 0;

  Future<void> _send() async {
    try {
      if (widget.toId == allMics) {
        final j = asJson(
          await ref.read(apiProvider).post(
            '/lively/rooms/${widget.placeId}/gift-mics',
            {
              'giftId': _gift!['id'],
              'quantity': _quantity,
              'idempotencyKey': _key,
            },
          ),
        );
        ref.invalidate(walletProvider);
        if (!mounted) return;
        setState(() {
          _sent++;
          _key = newClientId();
        });
        toast(
          context,
          context.s(j['stopped'] == null ? 'mics.done' : 'mics.partial', {
            'n': context.number(j['sent'] as int),
          }),
        );
        return;
      }
      await ref.read(apiProvider).post('/gifts/send', {
        'giftId': _gift!['id'],
        'toUserId': widget.toId,
        'quantity': _quantity,
        'place': {
          'kind': widget.place,
          if (widget.placeId != null) 'id': widget.placeId,
        },
        'idempotencyKey': _key,
      });
      ref.invalidate(walletProvider);
      if (!mounted) return;
      if (widget.place == 'room') {
        // In a room the sheet stays open: press again for a combo (×2, ×3…).
        setState(() {
          _sent++;
          _key = newClientId();
        });
        return;
      }
      final done = context.s('giftSent', {'name': widget.toName});
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) setState(() => _error = errorText(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final gifts = ref.watch(giftsProvider);
    final balance =
        ref.watch(walletProvider).valueOrNull?['balance'] as int? ?? 0;
    final total = (_gift?['price'] as int? ?? 0) * _quantity;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .68,
        child: Column(
          children: [
            ListTile(
              title: Text(
                s('giftFor', {'name': widget.toName}),
                style: context.text.titleLarge,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: s('giftSounds'),
                    icon: Icon(
                      ref.watch(giftSoundsProvider)
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                    ),
                    onPressed: () => ref
                        .read(giftSoundsProvider.notifier)
                        .set(!ref.read(giftSoundsProvider)),
                  ),
                  InkWell(
                    onTap: () => context.push('/wallet'),
                    child: CoinText(balance),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final k in const [
                    null,
                    'basic',
                    'premium',
                    'animals',
                    'animated',
                    'vip',
                  ])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(
                        label: Text(s(k == null ? 'all' : 'gifts.$k')),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: gifts.when(
                loading: () => loader,
                error: (e, _) =>
                    ErrorState(e, onRetry: () => ref.invalidate(giftsProvider)),
                data: (all) => GridView.count(
                  crossAxisCount: 4,
                  childAspectRatio: .78,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final (i, g) in [
                      for (final g in all)
                        if ((g['places'] as List).contains(widget.place) &&
                            (_kind == null || g['category'] == _kind))
                          g,
                    ].indexed)
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => _choose(gift: g),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            color: _gift?['id'] == g['id']
                                ? context.colors.raised
                                : null,
                            border: Border.all(
                              color: _gift?['id'] == g['id']
                                  ? rarityColor(g['rarity'] as String?)
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              MovingGift(g, clock: _clock, phase: i * .37),
                              Text(
                                localName(g, s.arabic),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.labelSmall,
                              ),
                              CoinText(
                                g['price'] as int,
                                style: context.text.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_gift != null)
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  children: [
                    for (final q in const [1, 5, 10, 20, 50, 99])
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: ChoiceChip(
                          label: Text('×${context.number(q)}'),
                          selected: _quantity == q,
                          onSelected: (_) => _choose(quantity: q),
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  if (_gift != null) ...[
                    OutlinedButton(
                      onPressed: () {
                        final effect = _gift!['effect'] as String? ?? 'sparkle';
                        tryGift(context, _gift!);
                        final sound = giftSound(
                          effect,
                          _gift!['sound'] as String?,
                        );
                        if (ref.read(giftSoundsProvider)) {
                          GiftAudio.forGift(
                            sound,
                            _gift!['soundUrl'] as String?,
                          );
                        }
                      },
                      child: Text(s('tryIt')),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: _gift != null && total > balance
                        ? FilledButton(
                            onPressed: () => context.push('/wallet'),
                            child: Text(s('needCoins')),
                          )
                        : BusyButton(
                            label: _gift == null
                                ? s('send')
                                : _sent > 0
                                ? '${s('mics.again')} · x${context.number(_sent + 1)}'
                                : widget.toId == allMics
                                ? '${s('send')} (${context.number(total)} × 🎤)'
                                : '${s('send')} (${context.number(total)})',
                            onPressed: _gift == null ? null : _send,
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

/// A gift for everyone in the room to see: who sent it, to whom, and its own animation.
/// A small one passes at the side; a precious one takes the whole room. An animal or a vehicle always
/// crosses the whole room, and makes its sound if this phone has gift sounds on. It never blocks touches.
class GiftEffect extends ConsumerStatefulWidget {
  const GiftEffect(this.event, {super.key});
  final Json event;

  static bool isGrand(Json gift) =>
      (gift['price'] as int? ?? 0) * (gift['quantity'] as int? ?? 1) >= 200;

  /// How long the gift stays on the screen.
  static double seconds(Json gift) =>
      giftSeconds(gift['effect'] as String?, gift['seconds']);

  @override
  ConsumerState<GiftEffect> createState() => _GiftEffectState();
}

class _GiftEffectState extends ConsumerState<GiftEffect> {
  Json get _gift => asJson(widget.event['gift']);

  @override
  void initState() {
    super.initState();
    final sound = giftSound(
      _gift['effect'] as String?,
      _gift['sound'] as String?,
    );
    if (ref.read(giftSoundsProvider)) {
      GiftAudio.forGift(sound, _gift['soundUrl'] as String?);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gift = _gift;
    final event = widget.event;
    final quantity = gift['quantity'] as int? ?? 1;
    final color = rarityColor(gift['rarity'] as String?);
    final grand = GiftEffect.isGrand(gift);
    final effect = gift['effect'] as String? ?? 'sparkle';
    final words = gift['toAll'] == true
        ? context.s('mics.giftAll', {
            'from': event['fromName'] as String,
            'n': context.number(gift['toCount'] as int? ?? 0),
          })
        : context.s('giftFromTo', {
            'from': event['fromName'] as String,
            'to': gift['toName'] as String,
          });
    final count = quantity > 1 ? _Count(quantity, size: grand ? 40 : 24) : null;
    final line = Container(
      margin: const EdgeInsetsDirectional.only(start: 10, end: 60),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 12, 6),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [const Color(0xF0141A2B), color.withAlpha(220)],
        ),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              words,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelLarge?.copyWith(color: Colors.white),
            ),
          ),
          const SizedBox(width: 8),
          GiftIcon(gift, size: 38, animate: true),
          if (count != null) count,
        ],
      ),
    );
    if (gift['plain'] == true) {
      // Only the picture and the sound the team uploaded: no stage, no sparks, no dimming.
      return IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            PlainGift(
              art: giftArt(gift),
              seconds: GiftEffect.seconds(gift),
              display: gift['display'],
            ),
            Align(
              alignment: const AlignmentDirectional(-1, -.62),
              child: _SlideIn(child: line),
            ),
          ],
        ),
      );
    }
    if (actors.containsKey(effect)) {
      // The animal or the vehicle is the show: the words wait at the top, out of its way.
      final seconds = GiftEffect.seconds(gift);
      return IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (grand) _Dim(seconds: seconds),
            if (hasArt(gift))
              GiftStage(
                effect,
                art: giftArt(gift),
                seconds: seconds,
                facesRight: gift['faces'] == 'right',
                scale: giftScale(gift['display']),
              )
            else
              FxOnce(effect, seconds: seconds),
            Align(
              alignment: const AlignmentDirectional(-1, -.62),
              child: _SlideIn(child: line),
            ),
          ],
        ),
      );
    }
    if (!grand) {
      return IgnorePointer(
        child: Align(
          alignment: const AlignmentDirectional(-1, .35),
          child: _SlideIn(child: line),
        ),
      );
    }
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _Dim(seconds: GiftEffect.seconds(gift)),
          FxOnce(effect, seconds: GiftEffect.seconds(gift)),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Hero(
                  color: color,
                  child: GiftIcon(gift, size: 130, animate: true),
                ),
                const SizedBox(height: 6),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    gradient: SamarColors.gold,
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: Text(
                    words,
                    textAlign: TextAlign.center,
                    style: context.text.titleMedium?.copyWith(
                      color: Precious.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  localName(gift, context.s.arabic),
                  style: context.text.titleLarge?.copyWith(color: Colors.white),
                ),
                if (count != null) count,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quiets the room for a moment, so a grand gift can be seen on any theme.
class _Dim extends StatelessWidget {
  const _Dim({this.seconds = 4.2});
  final double seconds;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: Duration(milliseconds: (seconds * 1000).round()),
    builder: (_, v, __) => ColoredBox(
      color: Colors.black.withAlpha(
        (150 * (v < .1 ? v * 10 : (v > .85 ? (1 - v) / .15 : 1))).round(),
      ),
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero({required this.color, required this.child});
  final Color color;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    final lit = SizedBox(
      width: 250,
      height: 210,
      child: FxPaint((c, size, t) {
        final x = size.width / 2, y = size.height / 2;
        c.glow(x, y, 120, 105, rgb, .75);
        for (var i = 0; i < 12; i++) {
          final a = i / 12 * math.pi * 2 + t * .5;
          c.line(
            x + math.cos(a) * 60,
            y + math.sin(a) * 60,
            x + math.cos(a) * 118,
            y + math.sin(a) * 100,
            i.isEven ? 7 : 3,
            0xF8DE9A,
            .28,
          );
        }
      }, child: Center(child: child)),
    );
    if (context.still) return lit;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .1, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: Curves.elasticOut,
      child: lit,
      builder: (_, v, child) => Transform.scale(scale: v, child: child),
    );
  }
}

class _SlideIn extends StatelessWidget {
  const _SlideIn({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (context.still) return child;
    final side = Directionality.of(context) == TextDirection.rtl ? 1 : -1;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 550),
      curve: Curves.easeOutBack,
      child: child,
      builder: (_, v, child) => Transform.translate(
        offset: Offset(side * 280 * (1 - v), 0),
        child: child,
      ),
    );
  }
}

/// ×99, counting up.
class _Count extends StatelessWidget {
  const _Count(this.quantity, {required this.size});
  final int quantity;
  final double size;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(
      begin: context.still ? quantity.toDouble() : 1,
      end: quantity.toDouble(),
    ),
    duration: const Duration(milliseconds: 1400),
    curve: Curves.easeOut,
    builder: (_, v, __) => Text(
      ' ×${context.number(v.round())}',
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        fontSize: size,
        height: 1.2,
        fontWeight: FontWeight.w800,
        fontStyle: FontStyle.italic,
        color: const Color(0xFFF8DE9A),
        shadows: const [Shadow(blurRadius: 8)],
      ),
    ),
  );
}

/// A grand gift in any public room is told to everyone. Tapping the line opens that room.
class GiftNews extends ConsumerStatefulWidget {
  const GiftNews({super.key, required this.child, required this.onOpen});
  final Widget child;
  final void Function(String roomId) onOpen;
  @override
  ConsumerState<GiftNews> createState() => _GiftNewsState();
}

class _GiftNewsState extends ConsumerState<GiftNews> {
  final _waiting = <Json>[];
  Json? _now;
  Timer? _timer;
  late final StreamSubscription<ServerEvent> _sub = ref
      .read(socketProvider)
      .events
      .listen((e) {
        if (e.name != 'gift:news' || _waiting.length > 5) return;
        _waiting.add(e.data);
        if (_now == null) _next();
      });

  @override
  void initState() {
    super.initState();
    _sub; // starts listening now
  }

  void _next() {
    if (!mounted) return;
    setState(() => _now = _waiting.isEmpty ? null : _waiting.removeAt(0));
    if (_now != null) _timer = Timer(const Duration(seconds: 6), _next);
  }

  @override
  void dispose() {
    _sub.cancel();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    return Stack(
      children: [
        widget.child,
        if (now != null)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 4,
            left: 12,
            right: 12,
            child: _SlideIn(
              key: ObjectKey(now),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    widget.onOpen(now['roomId'] as String);
                    _timer?.cancel();
                    _next();
                  },
                  child: Shine(
                    child: Precious(
                      metal: true,
                      radius: 18,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          GiftIcon(asJson(now['gift']), size: 30),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              context.s('giftNews', {
                                'from': now['fromName'] as String,
                                'to': asJson(now['gift'])['toName'] as String,
                                'gift': localName(
                                  asJson(now['gift']),
                                  context.s.arabic,
                                ),
                                'room': now['roomName'] as String,
                              }),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelMedium?.copyWith(
                                color: Precious.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
