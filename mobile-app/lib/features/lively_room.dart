import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import 'gifts.dart';
import '../shared/widgets.dart';

/// «الغرفة الحية»: the room's lively look. The classic look stays one tap away (حسابي ← شكل الغرفة).
class RoomStyle extends Notifier<String> {
  @override
  String build() =>
      ref.read(storeProvider).read<String>('roomStyle') ?? 'lively';
  void set(String style) {
    ref.read(storeProvider).write('roomStyle', style);
    state = style;
  }
}

final roomStyleProvider = NotifierProvider<RoomStyle, String>(RoomStyle.new);

/// The neon colors of the lively room.
abstract final class Neon {
  static const pink = Color(0xFFFF4FB4);
  static const violet = Color(0xFF8B5CFF);
  static const cyan = Color(0xFF3FE0FF);
  static const gold = Color(0xFFFFC94D);
  static const deep = Color(0xFF2A0F4F);
  static const night = Color(0xFF14082B);
}

// ---------------------------------------------------------------- backdrop
/// Behind the whole room: the picture the administrators chose, or a living purple sky with drifting lights.
class LivelyBackdrop extends StatefulWidget {
  const LivelyBackdrop({super.key, this.imageUrl});
  final String? imageUrl;
  @override
  State<LivelyBackdrop> createState() => _LivelyBackdropState();
}

class _LivelyBackdropState extends State<LivelyBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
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
    final url = widget.imageUrl;
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF5B1E9E), Color(0xFF8E2C9C), Neon.night],
              stops: [0, .45, 1],
            ),
          ),
        ),
        if (url != null)
          Image.network(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        // Darker at the bottom, so the messages stay easy to read on any picture.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: url == null ? .05 : .25),
                Colors.black.withValues(alpha: url == null ? .25 : .55),
              ],
            ),
          ),
        ),
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _t,
            builder: (_, __) =>
                CustomPaint(painter: _Bokeh(_t.value), size: Size.infinite),
          ),
        ),
      ],
    );
  }
}

class _Bokeh extends CustomPainter {
  _Bokeh(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(11);
    final paint = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    const colors = [Neon.pink, Neon.violet, Neon.cyan, Neon.gold];
    for (var i = 0; i < 22; i++) {
      final speed = .3 + rnd.nextDouble() * .7;
      final y = size.height * (1.1 - ((t * speed + rnd.nextDouble()) % 1.2));
      final x =
          size.width * rnd.nextDouble() +
          math.sin(t * math.pi * 2 * speed + i) * 18;
      final r = 3 + rnd.nextDouble() * 9;
      final glow = .12 + .18 * (math.sin(t * math.pi * 8 + i) + 1) / 2;
      paint.color = colors[i % 4].withValues(alpha: glow);
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  @override
  bool shouldRepaint(_Bokeh old) => old.t != t;
}

// ---------------------------------------------------------------- seats
/// A seat of the lively room: a turning neon ring, waves when the person speaks.
class NeonSeat extends StatefulWidget {
  const NeonSeat({
    super.key,
    required this.user,
    required this.size,
    required this.level,
    required this.label,
    this.locked = false,
    this.muted = false,
    this.time,
    this.colors = const [Neon.pink, Neon.violet, Neon.cyan, Neon.pink],
    this.charm = 0,
    this.crown = false,
    this.reaction,
    required this.onTap,
  });
  final UserCard? user;

  /// Coins of the gifts this person got during the session, shown as ❤ 2.2K under the name.
  final int charm;

  /// The most loved seat now wears a crown.
  final bool crown;

  /// An emoji they just sent: (emoji, when), shown big over the face for a moment.
  final (String, int)? reaction;
  final double size, level;
  final String label;
  final String? time;
  final bool locked, muted;
  final List<Color> colors;
  final VoidCallback onTap;
  @override
  State<NeonSeat> createState() => _NeonSeatState();
}

class _NeonSeatState extends State<NeonSeat> with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  late final AnimationController _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    _spin.repeat();
  }

  @override
  void didUpdateWidget(NeonSeat old) {
    super.didUpdateWidget(old);
    final talking = widget.level > .05 && !context.still;
    if (talking && !_wave.isAnimating) _wave.repeat();
    if (!talking && _wave.isAnimating) _wave.stop();
  }

  @override
  void dispose() {
    _spin.dispose();
    _wave.dispose();
    super.dispose();
  }

  /// The crown above and the emoji over the face.
  Widget _withExtras(Widget face, double size) {
    final r = widget.reaction;
    final fresh =
        r != null && DateTime.now().millisecondsSinceEpoch - r.$2 < 2600;
    if (!widget.crown && !fresh) return face;
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        face,
        if (widget.crown)
          Positioned(
            top: -size * .42,
            child: Text('👑', style: TextStyle(fontSize: size * .38)),
          ),
        if (fresh)
          TweenAnimationBuilder<double>(
            key: ValueKey(r.$2),
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 600),
            curve: Curves.elasticOut,
            builder: (_, v, child) => Transform.scale(scale: v, child: child),
            child: Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: .35),
              ),
              child: Text(r.$1, style: TextStyle(fontSize: size * .55)),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final user = widget.user;
    final talking = widget.level > .05;
    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: size + 20,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size + 18,
              height: size + 18,
              child: AnimatedBuilder(
                animation: Listenable.merge([_spin, _wave]),
                builder: (context, _) => CustomPaint(
                  painter: _Ring(
                    spin: context.still ? 0 : _spin.value,
                    wave: talking ? _wave.value : -1,
                    colors: user == null
                        ? [Colors.white24, Colors.white10, Colors.white24]
                        : widget.colors,
                    glow: user == null ? 0 : .35 + widget.level * .65,
                  ),
                  child: Center(
                    child: user != null
                        ? _withExtras(Avatar.of(user, size: size), size)
                        : Container(
                            width: size,
                            height: size,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white.withValues(alpha: .08),
                            ),
                            child: Icon(
                              widget.locked
                                  ? Icons.lock_outline
                                  : Icons.event_seat_rounded,
                              color: Colors.white54,
                              size: size * .42,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.muted)
                  const Icon(Icons.mic_off, size: 11, color: Colors.white60),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                ),
              ],
            ),
            if (user != null && widget.charm > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.favorite, size: 10, color: Neon.pink),
                  const SizedBox(width: 2),
                  Text(
                    compactNumber(widget.charm),
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            if (widget.time != null && user != null)
              Text(
                widget.time!,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white60, fontSize: 9),
              ),
          ],
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring({
    required this.spin,
    required this.wave,
    required this.colors,
    required this.glow,
  });
  final double spin, wave, glow;
  final List<Color> colors;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 4;
    if (wave >= 0) {
      // Two waves going out while the person speaks.
      for (final k in [0.0, .5]) {
        final p = (wave + k) % 1;
        canvas.drawCircle(
          c,
          r + p * 10,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = colors.first.withValues(alpha: (1 - p) * .7),
        );
      }
    }
    final rect = Rect.fromCircle(center: c, radius: r);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..shader = SweepGradient(
        colors: colors,
        transform: GradientRotation(spin * math.pi * 2),
      ).createShader(rect);
    if (glow > 0) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = colors.first.withValues(alpha: glow * .5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawCircle(c, r, ring);
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.spin != spin || old.wave != wave || old.glow != glow;
}

/// The round glowing button in the middle of the two big seats.
class MicOrb extends StatefulWidget {
  const MicOrb({super.key, required this.icon, this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  @override
  State<MicOrb> createState() => _MicOrbState();
}

class _MicOrbState extends State<MicOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  @override
  void initState() {
    super.initState();
    _t.repeat(reverse: true);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.tooltip ?? '',
    child: GestureDetector(
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _t,
        builder: (_, child) => Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Neon.cyan, Neon.violet],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: Neon.cyan.withValues(alpha: .35 + _t.value * .35),
                blurRadius: 14 + _t.value * 14,
                spreadRadius: 1 + _t.value * 3,
              ),
            ],
            border: Border.all(color: Colors.white70, width: 2),
          ),
          child: child,
        ),
        child: Icon(widget.icon, color: Colors.white, size: 28),
      ),
    ),
  );
}

// ---------------------------------------------------------------- hearts & heat
class Pulse {
  const Pulse({
    this.heat = 0,
    this.goal = 300,
    this.burst = 0,
    this.boom = 0,
    this.boomBy,
  });
  final int heat, goal;

  /// Grows by the hearts that arrived; the layer draws the difference.
  final int burst;

  /// Grows by one for each fireworks.
  final int boom;
  final String? boomBy;
  Pulse copyWith({
    int? heat,
    int? goal,
    int? burst,
    int? boom,
    String? boomBy,
  }) => Pulse(
    heat: heat ?? this.heat,
    goal: goal ?? this.goal,
    burst: burst ?? this.burst,
    boom: boom ?? this.boom,
    boomBy: boomBy ?? this.boomBy,
  );
}

final pulseProvider = NotifierProvider.autoDispose
    .family<PulseController, Pulse, String>(PulseController.new);

class PulseController extends AutoDisposeFamilyNotifier<Pulse, String> {
  Timer? _send;
  int _waiting = 0;
  String get _base => '/lively/rooms/$arg';

  @override
  Pulse build(String arg) {
    final myId = ref.read(myIdProvider);
    listenLive(ref, (e) {
      if (e.data['roomId'] != arg) return;
      if (e.name == 'room:hearts') {
        // My own hearts were drawn when I tapped.
        final mine = e.data['by'] == myId;
        state = state.copyWith(
          heat: e.data['heat'] as int? ?? state.heat,
          goal: e.data['goal'] as int? ?? state.goal,
          burst: mine ? state.burst : state.burst + (e.data['n'] as int? ?? 1),
        );
      } else if (e.name == 'room:fireworks') {
        HapticFeedback.heavyImpact();
        state = state.copyWith(
          heat: 0,
          boom: state.boom + 1,
          boomBy: e.data['byName'] as String?,
        );
      }
    });
    ref.onDispose(() => _send?.cancel());
    _load();
    return const Pulse();
  }

  Future<void> _load() async {
    try {
      final j = asJson(await ref.read(apiProvider).get('$_base/heat'));
      state = state.copyWith(heat: j['heat'] as int, goal: j['goal'] as int);
    } catch (_) {}
  }

  /// A tap: drawn at once, sent with the next ones a moment later.
  void heart() {
    HapticFeedback.selectionClick();
    state = state.copyWith(
      burst: state.burst + 1,
      heat: math.min(state.goal, state.heat + 1),
    );
    _waiting++;
    _send ??= Timer(const Duration(milliseconds: 450), () async {
      final n = math.min(10, _waiting);
      _waiting = 0;
      _send = null;
      try {
        final j = asJson(
          await ref.read(apiProvider).post('$_base/hearts', {'n': n}),
        );
        state = state.copyWith(heat: j['heat'] as int);
      } catch (_) {}
    });
  }
}

/// Hearts floating up from the corner, and fireworks over everything when the room is full of warmth.
class HeartsLayer extends ConsumerStatefulWidget {
  const HeartsLayer(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<HeartsLayer> createState() => _HeartsLayerState();
}

class _Heart {
  _Heart(this.born, this.x, this.color, this.size, this.sway);
  final int born;
  final double x, size, sway;
  final Color color;
}

class _HeartsLayerState extends ConsumerState<HeartsLayer>
    with SingleTickerProviderStateMixin {
  final _hearts = <_Heart>[];
  final _rnd = math.Random();
  late final AnimationController _tick = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  int _boom = 0;

  void _spawn(int n) {
    if (context.still) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    const colors = [
      Neon.pink,
      Color(0xFFFF2E55),
      Neon.violet,
      Neon.gold,
      Colors.white,
    ];
    for (var i = 0; i < math.min(n, 14); i++) {
      _hearts.add(
        _Heart(
          now + i * 90,
          .70 + _rnd.nextDouble() * .25,
          colors[_rnd.nextInt(colors.length)],
          16 + _rnd.nextDouble() * 16,
          _rnd.nextDouble() * math.pi * 2,
        ),
      );
    }
    if (!_tick.isAnimating) _tick.repeat();
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pulseProvider(widget.roomId), (before, now) {
      final added = now.burst - (before?.burst ?? 0);
      if (added > 0) _spawn(added);
      if (now.boom != (before?.boom ?? 0)) setState(() => _boom = now.boom);
    });
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _tick,
            builder: (_, __) {
              final now = DateTime.now().millisecondsSinceEpoch;
              _hearts.removeWhere((h) => now - h.born > 2600);
              if (_hearts.isEmpty && _tick.isAnimating) _tick.stop();
              return CustomPaint(painter: _HeartsPainter(_hearts, now));
            },
          ),
          if (_boom > 0) FxOnce('fireworks', key: ValueKey(_boom), seconds: 5),
        ],
      ),
    );
  }
}

class _HeartsPainter extends CustomPainter {
  _HeartsPainter(this.hearts, this.now);
  final List<_Heart> hearts;
  final int now;
  @override
  void paint(Canvas canvas, Size size) {
    for (final h in hearts) {
      final p = (now - h.born) / 2600;
      if (p < 0) continue;
      final y = size.height * (1 - p * .75) - 40;
      final x = size.width * h.x + math.sin(p * 6 + h.sway) * 22;
      final s = h.size * (p < .15 ? p / .15 : 1);
      final a = p > .7 ? (1 - p) / .3 : 1.0;
      final path = Path()
        ..moveTo(x, y + s * .35)
        ..cubicTo(x - s, y - s * .25, x - s * .45, y - s * .9, x, y - s * .4)
        ..cubicTo(x + s * .45, y - s * .9, x + s, y - s * .25, x, y + s * .35)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = h.color.withValues(alpha: a.clamp(0, 1) * .95),
      );
    }
  }

  @override
  bool shouldRepaint(_HeartsPainter old) => true;
}

/// The room's warmth: a thin glowing bar that fills with hearts. Full → fireworks for everyone.
class HeatBar extends ConsumerWidget {
  const HeatBar(this.roomId, {super.key});
  final String roomId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(pulseProvider(roomId));
    final f = p.goal == 0 ? 0.0 : (p.heat / p.goal).clamp(0.0, 1.0);
    return Tooltip(
      message: context.s('lively.heat', {
        'n': context.number(p.heat),
        'goal': context.number(p.goal),
      }),
      child: Row(
        children: [
          const Text('🔥', style: TextStyle(fontSize: 13)),
          const SizedBox(width: 4),
          Expanded(
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: Colors.white12,
                borderRadius: BorderRadius.circular(3),
              ),
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: f,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    gradient: const LinearGradient(
                      colors: [Neon.gold, Neon.pink, Neon.violet],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Neon.pink.withValues(alpha: .6),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- radio
final radioProvider = AsyncNotifierProvider.autoDispose
    .family<RadioController, Json?, String>(RadioController.new);

class RadioController extends AutoDisposeFamilyAsyncNotifier<Json?, String> {
  String get _path => '/lively/rooms/$arg/radio';
  Api get _api => ref.read(apiProvider);

  /// When the last state arrived, to know how far the song went since.
  int received = 0;

  @override
  Future<Json?> build(String arg) async {
    listenLive(ref, (e) {
      if (e.name == 'radio:update' && e.data['roomId'] == arg) {
        received = DateTime.now().millisecondsSinceEpoch;
        state = AsyncData(e.data);
      }
    }, onReconnect: ref.invalidateSelf);
    final j = asJson(await _api.get(_path));
    received = DateTime.now().millisecondsSinceEpoch;
    return j;
  }

  void _take(dynamic j) {
    received = DateTime.now().millisecondsSinceEpoch;
    state = AsyncData(asJson(j));
  }

  Future<void> add(String url, String? title) async => _take(
    await _api.post(_path, {
      'url': url,
      if (title != null && title.isNotEmpty) 'title': title,
    }),
  );
  Future<void> next(
    String trackId, {
    bool ended = false,
    double? seconds,
  }) async => _take(
    await _api.post('$_path/next', {
      'trackId': trackId,
      'ended': ended,
      if (seconds != null && seconds >= 1) 'seconds': seconds,
    }),
  );
  Future<void> length(String trackId, double seconds) =>
      _api.put('$_path/length', {'trackId': trackId, 'seconds': seconds});
  Future<void> remove(String trackId) async =>
      _take(await _api.delete('$_path/$trackId'));
  Future<void> stop() => _api.delete(_path);
}

/// My own switch for the radio: off means my phone stays quiet, the room keeps playing.
class RadioOn extends Notifier<bool> {
  @override
  bool build() => ref.read(storeProvider).read<bool>('radioOn') ?? true;
  void set(bool on) {
    ref.read(storeProvider).write('radioOn', on);
    state = on;
  }
}

final radioOnProvider = NotifierProvider<RadioOn, bool>(RadioOn.new);

/// Plays the room's radio on this phone, at the same second as everyone, and shows what plays.
/// The sound mixes with the stage, so people talk over the music.
class RadioBar extends ConsumerStatefulWidget {
  const RadioBar(this.space, {super.key, this.lively = false});
  final Space space;
  final bool lively;
  @override
  ConsumerState<RadioBar> createState() => _RadioBarState();
}

class _RadioBarState extends ConsumerState<RadioBar>
    with SingleTickerProviderStateMixin {
  AudioPlayer? _player;
  String? _track;
  double? _seconds;
  bool _failed = false;
  final _subs = <StreamSubscription<dynamic>>[];
  late final AnimationController _eq = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  RadioController get _radio =>
      ref.read(radioProvider(widget.space.id).notifier);

  AudioPlayer _ready() {
    final have = _player;
    if (have != null) return have;
    final p = AudioPlayer(playerId: 'radio-${widget.space.id}');
    p
        .setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              audioFocus: AndroidAudioFocus.none,
              contentType: AndroidContentType.music,
              usageType: AndroidUsageType.media,
            ),
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playAndRecord,
              options: const {
                AVAudioSessionOptions.mixWithOthers,
                AVAudioSessionOptions.defaultToSpeaker,
                AVAudioSessionOptions.allowBluetooth,
              },
            ),
          ),
        )
        .ignore();
    _subs
      ..add(
        p.onDurationChanged.listen((d) {
          final t = _track;
          if (t == null || d.inSeconds < 1 || _seconds != null) return;
          _seconds = d.inMilliseconds / 1000;
          _radio.length(t, _seconds!).ignore();
        }),
      )
      ..add(
        p.onPlayerComplete.listen((_) {
          final t = _track;
          if (t != null)
            _radio.next(t, ended: true, seconds: _seconds).ignore();
        }),
      );
    return _player = p;
  }

  Future<void> _follow(Json? radio, bool on) async {
    final now = radio?['now'] == null ? null : asJson(radio!['now']);
    if (now == null || !on) {
      _track = null;
      if (_eq.isAnimating) _eq.stop();
      await _player?.stop();
      return;
    }
    if (!context.still && !_eq.isAnimating) _eq.repeat(reverse: true);
    if (_track == now['id']) return;
    _track = now['id'] as String;
    _seconds = (now['seconds'] as num?)?.toDouble();
    _failed = false;
    final passed =
        (DateTime.now().millisecondsSinceEpoch - _radio.received) / 1000;
    final at = (radio!['position'] as num).toDouble() + passed;
    try {
      final p = _ready();
      await p.stop();
      await p.setSource(UrlSource(now['url'] as String));
      if (now['stream'] != true && at > 1.5) {
        await p.seek(Duration(milliseconds: (at * 1000).round()));
      }
      await p.resume();
    } catch (e) {
      debugPrint('radio: $e');
      if (mounted && !_failed) {
        _failed = true;
        toast(context, context.s('radio.failed'));
      }
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    _eq.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final on = ref.watch(radioOnProvider);
    ref.listen(radioProvider(widget.space.id), (_, next) {
      _follow(next.valueOrNull, ref.read(radioOnProvider));
    });
    ref.listen(radioOnProvider, (_, next) {
      _track = null;
      _follow(ref.read(radioProvider(widget.space.id)).valueOrNull, next);
    });
    final radio = ref.watch(radioProvider(widget.space.id)).valueOrNull;
    final now = radio?['now'] == null ? null : asJson(radio!['now']);
    if (now == null) return const SizedBox.shrink();
    if (_track == null && on) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _follow(radio, on);
      });
    }
    final queued = (radio!['queue'] as List).length;
    final mayskip =
        widget.space.can('audio') || now['byId'] == ref.read(myIdProvider);
    final fg = widget.lively ? Colors.white : context.colors.ink;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: widget.lively
              ? Colors.black.withValues(alpha: .30)
              : context.colors.panel,
          border: Border.all(
            color: widget.lively
                ? Neon.pink.withValues(alpha: .5)
                : context.colors.line,
          ),
        ),
        child: Row(
          children: [
            AnimatedBuilder(
              animation: _eq,
              builder: (_, __) =>
                  _Equalizer(_eq.value, on ? Neon.pink : Colors.grey),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: () => showRadio(context, ref, widget.space),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '📻 ${now['title']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      queued > 0
                          ? '${s('song.by', {'name': '${now['byName']}'})} · ${s('radio.next', {'n': context.number(queued)})}'
                          : s('song.by', {'name': '${now['byName']}'}),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg.withValues(alpha: .7),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: s(on ? 'radio.mute' : 'radio.unmute'),
              icon: Icon(
                on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                color: fg,
                size: 20,
              ),
              onPressed: () => ref.read(radioOnProvider.notifier).set(!on),
            ),
            if (mayskip)
              IconButton(
                tooltip: s('song.skip'),
                icon: Icon(Icons.skip_next_rounded, color: fg, size: 22),
                onPressed: () =>
                    attempt(context, () => _radio.next(now['id'] as String)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Equalizer extends StatelessWidget {
  const _Equalizer(this.t, this.color);
  final double t;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    height: 18,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final k in [0.0, .35, .7, .2])
          Container(
            width: 3,
            height: 4 + 14 * ((math.sin((t + k) * math.pi * 2) + 1) / 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    ),
  );
}

/// The radio sheet: what plays, the queue, and a box for a new link.
Future<void> showRadio(BuildContext context, WidgetRef ref, Space space) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => _RadioSheet(space),
    );

class _RadioSheet extends ConsumerStatefulWidget {
  const _RadioSheet(this.space);
  final Space space;
  @override
  ConsumerState<_RadioSheet> createState() => _RadioSheetState();
}

class _RadioSheetState extends ConsumerState<_RadioSheet> {
  final _url = TextEditingController();
  final _title = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final radio = ref.watch(radioProvider(widget.space.id)).valueOrNull;
    final ctrl = ref.read(radioProvider(widget.space.id).notifier);
    final now = radio?['now'] == null ? null : asJson(radio!['now']);
    final queue = mapList(radio?['queue'], (t) => t);
    final myId = ref.read(myIdProvider);
    final staff = widget.space.can('audio');
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('📻 ${s('radio.title')}', style: context.text.titleLarge),
              const SizedBox(height: 4),
              Text(s('radio.about'), style: context.text.bodySmall),
              const SizedBox(height: 12),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: s('radio.link'),
                  hintText: 'https://…/song.mp3',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _title,
                maxLength: 80,
                decoration: InputDecoration(labelText: s('radio.songName')),
              ),
              BusyButton(
                label: s('radio.add'),
                onPressed: () async {
                  final url = _url.text.trim();
                  if (url.isEmpty) return;
                  await attempt(context, () async {
                    await ctrl.add(url, _title.text.trim());
                    _url.clear();
                    _title.clear();
                  });
                },
              ),
              const SizedBox(height: 16),
              if (now != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.graphic_eq, color: Neon.pink),
                  title: Text('${now['title']}'),
                  subtitle: Text(
                    s('radio.playing', {'name': '${now['byName']}'}),
                  ),
                ),
              for (final (i, t) in queue.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 14,
                    child: Text(context.number(i + 1)),
                  ),
                  title: Text(
                    '${t['title']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(s('song.by', {'name': '${t['byName']}'})),
                  trailing: staff || t['byId'] == myId
                      ? IconButton(
                          tooltip: s('delete'),
                          icon: const Icon(Icons.close),
                          onPressed: () => attempt(
                            context,
                            () => ctrl.remove(t['id'] as String),
                          ),
                        )
                      : null,
                ),
              if (now == null && queue.isEmpty) EmptyState(s('radio.empty')),
              if (staff && now != null)
                TextButton.icon(
                  onPressed: () => attempt(context, ctrl.stop),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(s('radio.stop')),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- top & tools
/// Who is in the room now, as little faces, with the count — like the top of a live room.
final hereFacesProvider = FutureProvider.autoDispose.family<Json, String>((
  ref,
  path,
) async {
  final timer = Timer(const Duration(seconds: 30), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return asJson(await ref.read(apiProvider).get('$path/online'));
});

class HereFaces extends ConsumerWidget {
  const HereFaces(this.space, {super.key, required this.onTap});
  final Space space;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(hereFacesProvider(space.path)).valueOrNull;
    final users = mapList(data?['users'], UserCard.fromJson).take(5).toList();
    final count = data?['count'] as int? ?? space.here;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 3, 8, 3),
        decoration: BoxDecoration(
          color: Colors.black26,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: users.isEmpty ? 0 : 22.0 + (users.length - 1) * 16,
              height: 24,
              child: Stack(
                children: [
                  for (final (i, u) in users.indexed)
                    PositionedDirectional(
                      start: i * 16.0,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white70, width: 1.2),
                        ),
                        child: Avatar.of(u, size: 22),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              context.number(count),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.white70, size: 16),
          ],
        ),
      ),
    );
  }
}

/// A round glass button of the lively room's tool row.
class RoundTool extends StatelessWidget {
  const RoundTool({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
    this.light = false,
  });
  final IconData icon;
  final bool light;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: light ? context.colors.panel : Colors.black.withValues(alpha: .28),
      shape: CircleBorder(
        side: BorderSide(color: light ? context.colors.line : Colors.white24),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(
            icon,
            color: color ?? (light ? context.colors.accentText : Colors.white),
            size: 21,
          ),
        ),
      ),
    ),
  );
}

/// The heart button: each tap sends a heart; holding it sends a stream of them.
class HeartButton extends ConsumerStatefulWidget {
  const HeartButton(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<HeartButton> createState() => _HeartButtonState();
}

class _HeartButtonState extends ConsumerState<HeartButton> {
  Timer? _hold;
  double _scale = 1;

  void _one() {
    ref.read(pulseProvider(widget.roomId).notifier).heart();
    setState(() => _scale = 1.25);
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _scale = 1);
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: context.s('lively.hearts'),
    child: GestureDetector(
      onTap: _one,
      onLongPressStart: (_) => _hold = Timer.periodic(
        const Duration(milliseconds: 220),
        (_) => _one(),
      ),
      onLongPressEnd: (_) => _hold?.cancel(),
      child: AnimatedScale(
        scale: _scale,
        duration: const Duration(milliseconds: 120),
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Color(0xFFFF6B9A), Color(0xFFFF2E55)],
            ),
            boxShadow: [
              BoxShadow(color: Neon.pink.withValues(alpha: .6), blurRadius: 14),
            ],
            border: Border.all(color: Colors.white70, width: 1.5),
          ),
          child: const Icon(
            Icons.favorite_rounded,
            color: Colors.white,
            size: 24,
          ),
        ),
      ),
    ),
  );
}

/// Picks a picture for behind the room, or removes it (administrators).
Future<void> setRoomBackground(
  BuildContext context,
  Future<dynamic> Function(String method, String tail, [Object? body]) act,
  bool has,
) async {
  final s = context.s;
  final pick = await choose<String>(context, [
    (
      value: 'pick',
      label: s('lively.bgPick'),
      icon: Icons.photo_library_outlined,
    ),
    if (has)
      (
        value: 'none',
        label: s('lively.bgRemove'),
        icon: Icons.hide_image_outlined,
      ),
  ], title: s('lively.background'));
  if (pick == null || !context.mounted) return;
  if (pick == 'none') {
    await attempt(context, () => act('PUT', '/background', {'mediaId': null}));
    return;
  }
  final file = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 1440,
    maxHeight: 2560,
    imageQuality: 85,
  );
  if (file == null || !context.mounted) return;
  final api = ProviderScope.containerOf(context).read(apiProvider);
  await attempt(context, () async {
    final media = await api.upload(
      File(file.path),
      purpose: 'space',
      mime: imageMime(file.path),
    );
    await act('PUT', '/background', {'mediaId': media});
  });
}

/// 2200 → 2.2K, 1500000 → 1.5M.
String compactNumber(int n) {
  String one(double v) => v >= 10
      ? v.toStringAsFixed(0)
      : v.toStringAsFixed(1).replaceAll('.0', '');
  if (n >= 1000000) return '${one(n / 1000000)}M';
  if (n >= 1000) return '${one(n / 1000)}K';
  return '$n';
}

// ---------------------------------------------------------------- seat reactions
/// user id → (emoji, when): the last emoji each person on the stage sent.
final reactionsProvider = NotifierProvider.autoDispose
    .family<Reactions, Map<String, (String, int)>, String>(Reactions.new);

class Reactions
    extends AutoDisposeFamilyNotifier<Map<String, (String, int)>, String> {
  @override
  Map<String, (String, int)> build(String arg) {
    listenLive(ref, (e) {
      if (e.name != 'audio:react' || e.data['roomId'] != arg) return;
      state = {
        ...state,
        '${e.data['userId']}': (
          '${e.data['emoji']}',
          DateTime.now().millisecondsSinceEpoch,
        ),
      };
    });
    return const {};
  }
}

const seatReactions = [
  '😂',
  '😍',
  '🥰',
  '😮',
  '😢',
  '😡',
  '👏',
  '🔥',
  '💯',
  '🎉',
  '❤️',
  '👍',
  '🙏',
  '😎',
  '🤣',
  '🥳',
  '😘',
  '🤔',
];

/// The emoji board of someone on the stage: one tap, and it shows big over their seat for everyone.
Future<void> showReactions(
  BuildContext context,
  WidgetRef ref,
  String roomId,
) => showModalBottomSheet<void>(
  context: context,
  builder: (sheet) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: [
          for (final e in seatReactions)
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                Navigator.pop(sheet);
                attempt(
                  context,
                  () => ref.read(apiProvider).post(
                    '/lively/rooms/$roomId/react',
                    {'emoji': e},
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(e, style: const TextStyle(fontSize: 32)),
              ),
            ),
        ],
      ),
    ),
  ),
);

// ---------------------------------------------------------------- gift combos
class _Combo {
  _Combo(this.from, this.gift, this.count, this.at);
  final String from;
  final Json gift;
  int count;
  int at;
  int bump = 0;
}

/// The same gift sent again and again by one person: a banner at the side counts it up, ×2, ×3 … ×66.
class GiftComboLayer extends ConsumerStatefulWidget {
  const GiftComboLayer(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<GiftComboLayer> createState() => _GiftComboLayerState();
}

class _GiftComboLayerState extends ConsumerState<GiftComboLayer> {
  final _combos = <String, _Combo>{};
  StreamSubscription<ServerEvent>? _sub;
  Timer? _sweep;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(socketProvider).events.listen((e) {
      if (e.name != 'gift:effect' || e.data['roomId'] != widget.roomId) return;
      final gift = asJson(e.data['gift']);
      final key =
          '${e.data['fromId']}:${gift['id'] ?? gift['icon']}:${gift['toAll'] == true ? '*' : gift['toId']}';
      final now = DateTime.now().millisecondsSinceEpoch;
      final n = gift['quantity'] as int? ?? 1;
      setState(() {
        final c = _combos[key];
        if (c != null && now - c.at < 4000) {
          c
            ..count += n
            ..at = now
            ..bump += 1;
        } else {
          _combos[key] = _Combo('${e.data['fromName']}', gift, n, now)
            ..bump = 0;
        }
      });
      _sweep ??= Timer.periodic(const Duration(seconds: 1), (_) {
        final now = DateTime.now().millisecondsSinceEpoch;
        if (!mounted) return;
        setState(() => _combos.removeWhere((_, c) => now - c.at > 4500));
        if (_combos.isEmpty) {
          _sweep?.cancel();
          _sweep = null;
        }
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sweep?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The first gift has its own effect; the banner is for the second one on.
    final shown = _combos.values.where((c) => c.bump > 0).toList()
      ..sort((a, b) => b.at - a.at);
    return IgnorePointer(
      child: Align(
        alignment: const AlignmentDirectional(-1, -.15),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final c in shown.take(2))
              _ComboBanner(
                c,
                key: ValueKey('${c.from}${c.gift['id']}${c.gift['toId']}'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ComboBanner extends StatelessWidget {
  const _ComboBanner(this.c, {super.key});
  final _Combo c;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final toAll = c.gift['toAll'] == true;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutBack,
      builder: (_, v, child) =>
          Transform.translate(offset: Offset((1 - v) * -220, 0), child: child),
      child: Container(
        margin: const EdgeInsetsDirectional.only(start: 8, bottom: 6),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 6, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: const LinearGradient(
            colors: [Color(0xE62A0F4F), Color(0xCCE0399B)],
          ),
          border: Border.all(color: Neon.gold.withValues(alpha: .7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.from,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                Text(
                  toAll
                      ? s('mics.sentAll')
                      : s('mics.sentTo', {'name': '${c.gift['toName'] ?? ''}'}),
                  style: const TextStyle(color: Colors.white70, fontSize: 10),
                ),
              ],
            ),
            const SizedBox(width: 6),
            GiftIcon(c.gift, size: 34, animate: true),
            const SizedBox(width: 4),
            TweenAnimationBuilder<double>(
              key: ValueKey(c.count),
              tween: Tween(begin: 1.8, end: 1),
              duration: const Duration(milliseconds: 420),
              curve: Curves.elasticOut,
              builder: (_, v, child) => Transform.scale(scale: v, child: child),
              child: Text(
                'x${c.count}',
                style: const TextStyle(
                  color: Neon.gold,
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  fontStyle: FontStyle.italic,
                  shadows: [Shadow(color: Color(0xFFFF6A1F), blurRadius: 10)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- celebrations
/// The decorations of each celebration, and its own words.
const parties = <String, List<String>>{
  'birthday': ['🎂', '🎈', '🎉', '🎁', '🧁', '🎊'],
  'wedding': ['💍', '💐', '🕊️', '💒', '🤍', '🥂'],
  'eid': ['🌙', '🏮', '✨', '🕌', '🍬', '🎁'],
  'victory': ['🏆', '🥇', '🎊', '👑', '⭐', '🎉'],
  'welcome': ['👋', '🌸', '🎈', '💐', '✨', '🤗'],
  'love': ['💖', '🌹', '💘', '💕', '🥰', '💌'],
};

/// The celebration of the room: emojis drifting over it and a banner on top, for everyone, while it lasts.
class PartyLayer extends StatefulWidget {
  const PartyLayer(this.party, {super.key});
  final Json party;
  @override
  State<PartyLayer> createState() => _PartyLayerState();
}

class _PartyLayerState extends State<PartyLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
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
    final kind = widget.party['kind'] as String? ?? 'birthday';
    final icons = parties[kind] ?? parties['birthday']!;
    final name = widget.party['name'] as String? ?? '';
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _t,
            builder: (_, __) =>
                CustomPaint(painter: _PartyPainter(_t.value, icons)),
          ),
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: const LinearGradient(
                  colors: [Neon.violet, Neon.pink],
                ),
                boxShadow: [
                  BoxShadow(
                    color: Neon.pink.withValues(alpha: .5),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: Text(
                '${icons.first} ${context.s('party.$kind${name.isEmpty ? '' : '.named'}', {'name': name})} ${icons[1]}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PartyPainter extends CustomPainter {
  _PartyPainter(this.t, this.icons);
  final double t;
  final List<String> icons;
  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(5);
    for (var i = 0; i < 14; i++) {
      final speed = .4 + rnd.nextDouble() * .6;
      final p = (t * speed + rnd.nextDouble()) % 1;
      final x =
          size.width * rnd.nextDouble() + math.sin(p * math.pi * 4 + i) * 16;
      final y = -30 + p * (size.height + 60);
      final painter = TextPainter(
        text: TextSpan(
          text: icons[i % icons.length],
          style: TextStyle(fontSize: 18 + rnd.nextDouble() * 14),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(math.sin(p * math.pi * 2 + i) * .4);
      painter.paint(canvas, Offset(-painter.width / 2, -painter.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PartyPainter old) => old.t != t;
}

/// The administrators' sheet: which celebration, and for whom.
Future<void> showPartySheet(
  BuildContext context,
  WidgetRef ref,
  Space space,
) async {
  final s = context.s;
  final kind = await choose<String>(context, [
    for (final k in parties.keys)
      (
        value: k,
        label: '${parties[k]!.first}  ${s('party.pick.$k')}',
        icon: null,
      ),
    if (space.party != null)
      (value: 'none', label: s('party.end'), icon: Icons.stop_circle_outlined),
  ], title: s('party.title'));
  if (kind == null || !context.mounted) return;
  String? name = '';
  if (kind != 'none' && kind != 'welcome') {
    name = await askText(
      context,
      s('party.forWhom'),
      hint: s('party.forWhomHint'),
    );
    if (name == null || !context.mounted) return;
  }
  await attempt(
    context,
    () => ref.read(apiProvider).put('/lively/rooms/${space.id}/party', {
      'kind': kind,
      'name': name ?? '',
    }),
  );
}
