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
import '../fx/fx.dart';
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

class _GiftSheetState extends ConsumerState<_GiftSheet> {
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

  Future<void> _send() async {
    try {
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
              trailing: InkWell(
                onTap: () => context.push('/wallet'),
                child: CoinText(balance),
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
                    for (final g in all)
                      if ((g['places'] as List).contains(widget.place) &&
                          (_kind == null || g['category'] == _kind))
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
                                GiftIcon(g),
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
                      onPressed: () => playFx(
                        context,
                        _gift!['effect'] as String? ?? 'sparkle',
                        seconds: 3.5,
                      ),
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
/// A small one passes at the side; a precious one takes the whole room. It never blocks touches.
class GiftEffect extends StatelessWidget {
  const GiftEffect(this.event, {super.key});
  final Json event;

  static bool isGrand(Json gift) =>
      (gift['price'] as int? ?? 0) * (gift['quantity'] as int? ?? 1) >= 200;

  @override
  Widget build(BuildContext context) {
    final gift = asJson(event['gift']);
    final quantity = gift['quantity'] as int? ?? 1;
    final color = rarityColor(gift['rarity'] as String?);
    final words = context.s('giftFromTo', {
      'from': event['fromName'] as String,
      'to': gift['toName'] as String,
    });
    final count = quantity > 1
        ? _Count(quantity, size: isGrand(gift) ? 40 : 24)
        : null;
    if (!isGrand(gift)) {
      return IgnorePointer(
        child: Align(
          alignment: const AlignmentDirectional(-1, .35),
          child: _SlideIn(
            child: Container(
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
                      style: context.text.labelLarge?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GiftIcon(gift, size: 38, animate: true),
                  if (count != null) count,
                ],
              ),
            ),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _Dim(),
          FxOnce(gift['effect'] as String? ?? 'sparkle', seconds: 4.2),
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
  const _Dim();
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: const Duration(milliseconds: 4200),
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
