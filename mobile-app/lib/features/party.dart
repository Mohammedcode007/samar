import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'lively_room.dart';

/// Celebrations and the sound board of a room.
///
/// A celebration starts with a show over the whole room (its own drawing, a Lottie, an SVG or a picture the
/// team uploaded), its music and a golden ribbon with the name; then its decorations stay over the room
/// until it ends. Everything about each one (drawing, sound, words, colors, how long) comes from the
/// dashboard: Catalog → الاحتفالات.

// ---------------------------------------------------------------- sounds
/// The room's own sounds (celebrations, the sound board): on unless I turn them off. Kept on this phone.
class RoomSoundsOn extends Notifier<bool> {
  @override
  bool build() => ref.read(storeProvider).read<bool>('roomSounds') ?? true;
  void set(bool on) {
    ref.read(storeProvider).write('roomSounds', on);
    state = on;
  }
}

final roomSoundsProvider = NotifierProvider<RoomSoundsOn, bool>(
  RoomSoundsOn.new,
);

/// Two players taking turns, mixed with the voices of the stage.
abstract final class RoomAudio {
  static final _players = <AudioPlayer>[];
  static int _next = 0;

  static AudioPlayer _ready() {
    if (_players.length < 2) {
      final p = AudioPlayer(playerId: 'room${_players.length}');
      p
          .setAudioContext(
            AudioContext(
              android: const AudioContextAndroid(
                audioFocus: AndroidAudioFocus.none,
                contentType: AndroidContentType.sonification,
                usageType: AndroidUsageType.game,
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
      _players.add(p);
      return p;
    }
    return _players[_next++ % _players.length];
  }

  /// `asset:party/birthday` (in the app) or an https link the team uploaded.
  static Future<void> play(String? sound, {double volume = .9}) async {
    if (sound == null || sound.isEmpty) return;
    try {
      final p = _ready();
      await p.stop();
      final source = sound.startsWith('asset:')
          ? AssetSource('sounds/${sound.substring(6)}.m4a')
          : UrlSource(sound);
      await p.play(source, volume: volume);
    } catch (e) {
      debugPrint('room sound $sound: $e');
    }
  }
}

// ---------------------------------------------------------------- celebrations
/// The celebrations a room can start, as the team set them in the dashboard.
final partiesProvider = FutureProvider<List<Json>>((ref) async {
  ref.watch(myIdProvider);
  return mapList(await ref.read(apiProvider).get('/lively/parties'), (j) => j);
});

/// The art of a celebration: a full link, or a path on our server.
String partyArtUrl(String path) =>
    path.startsWith('http') ? path : '$apiUrl$path';

Color _hex(String? h, Color or) {
  final v = int.tryParse((h ?? '').replaceFirst('#', ''), radix: 16);
  return v == null ? or : Color(0xFF000000 | v);
}

/// What the ribbon says: with a name, or without one.
String partyWords(BuildContext context, Json def, String name) {
  final ar = context.s.arabic;
  final withName = (ar ? def['bannerAr'] : def['bannerEn']) as String? ?? '';
  final plain = (ar ? def['bannerAr2'] : def['bannerEn2']) as String? ?? '';
  if (name.isNotEmpty && withName.isNotEmpty)
    return withName.replaceAll('{name}', name);
  return plain.isNotEmpty
      ? plain
      : '${def['icon']} ${ar ? def['nameAr'] : def['nameEn']}';
}

/// The celebration going on in a room now, and whether it just started (for its show).
class RoomParty {
  const RoomParty(this.party, {this.fresh = false});
  final Json? party;

  /// It started while I was here, or I came in just after: the big show plays.
  final bool fresh;
}

final roomPartyProvider = NotifierProvider.autoDispose
    .family<RoomPartyController, RoomParty, String>(RoomPartyController.new);

class RoomPartyController extends AutoDisposeFamilyNotifier<RoomParty, String> {
  /// Shows already played on this phone, so coming back to the room does not play the same one again.
  static final _shown = <String>{};

  @override
  RoomParty build(String arg) {
    listenLive(ref, (e) {
      if (e.name != 'room:party' || e.data['roomId'] != arg) return;
      final p = e.data['party'] == null ? null : asJson(e.data['party']);
      state = RoomParty(
        p,
        fresh: p != null && _shown.add('$arg:${p['startedAt']}'),
      );
    }, onReconnect: _load);
    _load();
    return const RoomParty(null);
  }

  Future<void> _load() async {
    try {
      final got = await ref.read(apiProvider).get('/lively/rooms/$arg/party');
      final p = got == null ? null : asJson(got);
      if (p == null) {
        state = const RoomParty(null);
        return;
      }
      // Coming in during the first minute: the show plays for me too.
      final started = DateTime.tryParse('${p['startedAt']}');
      final recent =
          started != null && DateTime.now().difference(started).inSeconds < 60;
      state = RoomParty(
        p,
        fresh: recent && _shown.add('$arg:${p['startedAt']}'),
      );
    } catch (_) {}
  }

  void ended() => state = const RoomParty(null);
}

/// Over the room while a celebration lasts: the show when it starts, then its decorations and a small banner.
class PartyStage extends ConsumerStatefulWidget {
  const PartyStage(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<PartyStage> createState() => _PartyStageState();
}

class _PartyStageState extends ConsumerState<PartyStage> {
  String? _showing;
  Timer? _end, _tick;

  void _maybeShow(RoomParty p) {
    final party = p.party;
    if (party == null || !p.fresh) return;
    final id = '${party['startedAt']}';
    if (_showing == id) return;
    setState(() => _showing = id);
    HapticFeedback.heavyImpact();
    final def = _def(party);
    if (def != null && ref.read(roomSoundsProvider))
      RoomAudio.play(def['sound'] as String?);
    _end?.cancel();
    _end = Timer(const Duration(milliseconds: 5600), () {
      if (mounted) setState(() => _showing = null);
    });
  }

  Json? _def(Json party) {
    final all = ref.read(partiesProvider).valueOrNull ?? const [];
    for (final d in all) {
      if (d['key'] == party['kind']) return d;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    // The banner counts down; the decorations leave when the time is up.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final p = ref.read(roomPartyProvider(widget.roomId)).party;
      if (p == null) return;
      final until = DateTime.tryParse('${p['until']}');
      if (until != null && until.isBefore(DateTime.now())) {
        ref.read(roomPartyProvider(widget.roomId).notifier).ended();
      } else {
        setState(() {});
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeShow(ref.read(roomPartyProvider(widget.roomId)));
    });
  }

  @override
  void dispose() {
    _end?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(roomPartyProvider(widget.roomId), (_, next) => _maybeShow(next));
    ref.watch(partiesProvider);
    final party = ref.watch(roomPartyProvider(widget.roomId)).party;
    if (party == null) return const SizedBox.shrink();
    final def = _def(party);
    if (def == null) return const SizedBox.shrink();
    final name = '${party['name'] ?? ''}';
    final c1 = _hex(def['color'] as String?, Neon.pink);
    final c2 = _hex(def['color2'] as String?, Neon.gold);
    final showing = _showing != null && !context.still;
    final left = DateTime.tryParse('${party['until']}')
        ?.difference(DateTime.now());
    return Stack(
      fit: StackFit.expand,
      children: [
        // The decorations stay all along, light, never in the way.
        if (def['loop'] != null && !context.still)
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: showing ? 0 : .9,
              duration: const Duration(milliseconds: 600),
              child: ArtView(
                partyArtUrl(def['loop'] as String),
                fit: BoxFit.cover,
              ),
            ),
          ),
        if (!showing)
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 52),
              child: _SmallBanner(
                text: partyWords(context, def, name),
                icon: '${def['icon']}',
                left: left,
                c1: c1,
                c2: c2,
              ),
            ),
          ),
        if (showing)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _showing = null),
              child: _Show(
                def: def,
                words: partyWords(context, def, name),
                by: '${party['byName']}',
                c1: c1,
                c2: c2,
                key: ValueKey(_showing),
              ),
            ),
          ),
      ],
    );
  }
}

class _Show extends StatelessWidget {
  const _Show({
    super.key,
    required this.def,
    required this.words,
    required this.by,
    required this.c1,
    required this.c2,
  });
  final Json def;
  final String words, by;
  final Color c1, c2;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 5600),
      builder: (context, v, _) {
        final fade = v < .06
            ? v / .06
            : v > .9
            ? (1 - v) / .1
            : 1.0;
        final ribbon = Curves.easeOutBack.transform(
          ((v - .12) / .2).clamp(0, 1),
        );
        return Opacity(
          opacity: fade.clamp(0.0, 1.0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (def['art'] != null)
                ArtView(
                  partyArtUrl(def['art'] as String),
                  fit: BoxFit.cover,
                  once: true,
                )
              else
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [
                        c1.withValues(alpha: .6),
                        Colors.black.withValues(alpha: .7),
                      ],
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '${def['icon']}',
                      style: const TextStyle(fontSize: 120),
                    ),
                  ),
                ),
              Align(
                alignment: const Alignment(0, .52),
                child: Transform.scale(
                  scale: ribbon,
                  child: GoldRibbon(
                    text: words,
                    sub: context.s('party.by', {'name': by}),
                    c1: c1,
                    c2: c2,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A golden ribbon with folded ends: the words of the celebration.
class GoldRibbon extends StatelessWidget {
  const GoldRibbon({
    super.key,
    required this.text,
    this.sub,
    required this.c1,
    required this.c2,
  });
  final String text;
  final String? sub;
  final Color c1, c2;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CustomPaint(
          painter: _RibbonPainter(c1, c2),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 46, vertical: 14),
            child: ShaderMask(
              shaderCallback: (r) => const LinearGradient(
                colors: [
                  Color(0xFFFFFBEA),
                  Color(0xFFFFE08A),
                  Color(0xFFFFFBEA),
                ],
              ).createShader(r),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  shadows: [
                    Shadow(
                      color: Color(0xAA3A1A00),
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              sub!,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
              ),
            ),
          ),
      ],
    );
  }
}

class _RibbonPainter extends CustomPainter {
  _RibbonPainter(this.c1, this.c2);
  final Color c1, c2;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    // The folded tails behind.
    final tail = Paint()..color = Color.lerp(c1, Colors.black, .35)!;
    for (final side in [-1.0, 1.0]) {
      final x = side < 0 ? 0.0 : w;
      final p = Path()
        ..moveTo(x + side * -14, 8)
        ..lineTo(x + side * 26, 8)
        ..lineTo(x + side * 14, h / 2 + 4)
        ..lineTo(x + side * 26, h + 8)
        ..lineTo(x + side * -14, h + 8)
        ..close();
      canvas.drawPath(p, tail);
    }
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, w, h),
      const Radius.circular(10),
    );
    canvas.drawRRect(
      body.shift(const Offset(0, 4)),
      Paint()
        ..color = Colors.black.withValues(alpha: .35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawRRect(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(c1, Colors.white, .25)!,
            c1,
            Color.lerp(c1, Colors.black, .25)!,
          ],
        ).createShader(Offset.zero & size),
    );
    // Gold edges.
    final gold = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..shader = const LinearGradient(
        colors: [
          Color(0xFFB07A1E),
          Color(0xFFFFF6CF),
          Color(0xFFF3C75A),
          Color(0xFFB07A1E),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRRect(body.deflate(3), gold);
    canvas.drawRRect(
      body.deflate(8),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = const Color(0x88FFF6CF),
    );
  }

  @override
  bool shouldRepaint(_RibbonPainter old) => old.c1 != c1 || old.c2 != c2;
}

class _SmallBanner extends StatelessWidget {
  const _SmallBanner({
    required this.text,
    required this.icon,
    required this.left,
    required this.c1,
    required this.c2,
  });
  final String text, icon;
  final Duration? left;
  final Color c1, c2;
  @override
  Widget build(BuildContext context) {
    final l = left;
    final time = l == null || l.isNegative
        ? ''
        : '${l.inMinutes}:${(l.inSeconds % 60).toString().padLeft(2, '0')}';
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(colors: [c1, Color.lerp(c1, c2, .6)!]),
          border: Border.all(color: const Color(0xFFFFE08A), width: 1.4),
          boxShadow: [
            BoxShadow(color: c1.withValues(alpha: .55), blurRadius: 14),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(icon, style: const TextStyle(fontSize: 16)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
            if (time.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                time,
                textDirection: TextDirection.ltr,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The sheet to start a celebration: every kind with its color, a name for whom, and a way to end one.
Future<void> showPartySheet(BuildContext context, WidgetRef ref, Space space) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PartySheet(space),
    );

class _PartySheet extends ConsumerStatefulWidget {
  const _PartySheet(this.space);
  final Space space;
  @override
  ConsumerState<_PartySheet> createState() => _PartySheetState();
}

class _PartySheetState extends ConsumerState<_PartySheet> {
  final _name = TextEditingController();
  String? _pick;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _start(String kind) async {
    await ref.read(apiProvider).put('/lively/rooms/${widget.space.id}/party', {
      'kind': kind,
      'name': kind == 'none' ? '' : _name.text.trim(),
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final parties = ref.watch(partiesProvider);
    final now = ref.watch(roomPartyProvider(widget.space.id)).party;
    final staff = widget.space.can('announce');
    final myId = ref.read(myIdProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .75,
          child: Column(
            children: [
              ListTile(
                title: Text(s('party.title'), style: context.text.titleLarge),
                subtitle: Text(s('party.about')),
              ),
              Expanded(
                child: parties.when(
                  loading: () => loader,
                  error: (e, _) => ErrorState(
                    e,
                    onRetry: () => ref.invalidate(partiesProvider),
                  ),
                  data: (all) => GridView.count(
                    crossAxisCount: 3,
                    childAspectRatio: 1,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    children: [
                      for (final d in all)
                        if (staff || d['staffOnly'] != true)
                          InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () {
                              setState(() => _pick = d['key'] as String);
                              if (ref.read(roomSoundsProvider))
                                RoomAudio.play(
                                  d['sound'] as String?,
                                  volume: .5,
                                );
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    _hex(d['color'] as String?, Neon.pink),
                                    _hex(d['color2'] as String?, Neon.gold),
                                  ],
                                ),
                                border: Border.all(
                                  color: _pick == d['key']
                                      ? Colors.white
                                      : Colors.transparent,
                                  width: 3,
                                ),
                                boxShadow: [
                                  if (_pick == d['key'])
                                    BoxShadow(
                                      color: _hex(
                                        d['color'] as String?,
                                        Neon.pink,
                                      ).withValues(alpha: .6),
                                      blurRadius: 14,
                                    ),
                                ],
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${d['icon']}',
                                    style: const TextStyle(fontSize: 34),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${s.arabic ? d['nameAr'] : d['nameEn']}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      shadows: [
                                        Shadow(
                                          color: Colors.black45,
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  controller: _name,
                  maxLength: 30,
                  decoration: InputDecoration(
                    labelText: s('party.forWhom'),
                    hintText: s('party.forWhomHint'),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Row(
                  children: [
                    if (now != null && (staff || now['byId'] == myId))
                      TextButton.icon(
                        onPressed: () => attempt(context, () => _start('none')),
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: Text(s('party.end')),
                      ),
                    const Spacer(),
                    BusyButton(
                      label: s('party.start'),
                      onPressed: _pick == null
                          ? null
                          : () => attempt(context, () => _start(_pick!)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- sound board
/// The board: each sound with its face. Everyone in the room hears it, with the face flying up.
const boardSounds = <String, String>{
  'applause': '👏',
  'cheer': '🙌',
  'zaghrouta': '🎊',
  'darbuka': '🪘',
  'drumroll': '🥁',
  'rimshot': '😆',
  'airhorn': '📯',
  'tada': '✨',
  'sadtrombone': '🎺',
  'crickets': '🦗',
  'heartbeat': '💓',
  'kiss': '😘',
  'boing': '🤪',
};

Future<void> playBoard(
  BuildContext context,
  WidgetRef ref,
  String roomId,
  String key,
) async {
  HapticFeedback.selectionClick();
  final j = asJson(
    await ref.read(apiProvider).post('/lively/rooms/$roomId/sound', {
      'key': key,
    }),
  );
  if (j['played'] != true && context.mounted)
    toast(context, context.s('board.busy'));
}

Future<void> showSoundBoard(
  BuildContext context,
  WidgetRef ref,
  Space space,
) => showModalBottomSheet<void>(
  context: context,
  builder: (sheet) => Consumer(
    builder: (sheet, ref, _) {
      final s = sheet.s;
      final on = ref.watch(roomSoundsProvider);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s('board.title'),
                      style: Theme.of(sheet).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: s(on ? 'board.mute' : 'board.unmute'),
                    icon: Icon(
                      on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                    ),
                    onPressed: () =>
                        ref.read(roomSoundsProvider.notifier).set(!on),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              GridView.count(
                shrinkWrap: true,
                crossAxisCount: 4,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: .95,
                children: [
                  for (final e in boardSounds.entries)
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => attempt(
                        sheet,
                        () => playBoard(sheet, ref, space.id, e.key),
                      ),
                      child: Ink(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: const LinearGradient(
                            colors: [Color(0xFF3A1670), Color(0xFF7A2A8C)],
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(e.value, style: const TextStyle(fontSize: 30)),
                            const SizedBox(height: 2),
                            Text(
                              s('board.${e.key}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  ),
);

/// Plays what someone pressed on the board, with its face flying up big and their name.
class SoundBurstLayer extends ConsumerStatefulWidget {
  const SoundBurstLayer(this.roomId, {super.key});
  final String roomId;
  @override
  ConsumerState<SoundBurstLayer> createState() => _SoundBurstLayerState();
}

class _SoundBurstLayerState extends ConsumerState<SoundBurstLayer> {
  StreamSubscription<ServerEvent>? _sub;
  final _bursts = <(int, String, String)>[];

  @override
  void initState() {
    super.initState();
    _sub = ref.read(socketProvider).events.listen((e) {
      if (e.name != 'room:sound' || e.data['roomId'] != widget.roomId) return;
      final key = '${e.data['key']}';
      if (ref.read(roomSoundsProvider)) RoomAudio.play('asset:board/$key');
      final id = DateTime.now().microsecondsSinceEpoch;
      setState(
        () =>
            _bursts.add((id, boardSounds[key] ?? '🔊', '${e.data['byName']}')),
      );
      Timer(const Duration(milliseconds: 2600), () {
        if (mounted) setState(() => _bursts.removeWhere((b) => b.$1 == id));
      });
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      children: [
        for (final b in _bursts)
          Positioned.fill(
            key: ValueKey(b.$1),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 2500),
              builder: (context, v, _) {
                final rnd = math.Random(b.$1);
                final x = -.5 + rnd.nextDouble();
                return Stack(
                  children: [
                    for (var k = 0; k < 6; k++)
                      Align(
                        alignment: Alignment(
                          x + (k - 2.5) * .12,
                          1.1 - v * (1.6 + k * .1),
                        ),
                        child: Opacity(
                          opacity: (1 - v).clamp(0.0, 1.0),
                          child: Transform.rotate(
                            angle: math.sin(v * 6 + k) * .4,
                            child: Text(
                              b.$2,
                              style: TextStyle(fontSize: 26.0 + (k % 3) * 10),
                            ),
                          ),
                        ),
                      ),
                    Align(
                      alignment: const Alignment(0, .55),
                      child: Opacity(
                        opacity: v < .1
                            ? v / .1
                            : v > .8
                            ? (1 - v) / .2
                            : 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            '${b.$2}  ${b.$3}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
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

/// One tap: applause for the whole room.
class ClapButton extends ConsumerWidget {
  const ClapButton(this.roomId, {super.key});
  final String roomId;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Tooltip(
    message: context.s('board.applause'),
    child: Material(
      color: Colors.black.withValues(alpha: .28),
      shape: const CircleBorder(side: BorderSide(color: Colors.white38)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () =>
            attempt(context, () => playBoard(context, ref, roomId, 'applause')),
        child: const SizedBox(
          width: 42,
          height: 42,
          child: Center(child: Text('👏', style: TextStyle(fontSize: 21))),
        ),
      ),
    ),
  );
}
