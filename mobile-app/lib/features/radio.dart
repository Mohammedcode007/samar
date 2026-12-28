import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';

/// The room radio: links of songs or online radios that everyone in the room hears at the same second,
/// straight from the link, while the stage keeps talking. The server keeps the queue and when each began.
const _pink = Color(0xFFE0399B);

// ---------------------------------------------------------------- radio
final radioProvider = AsyncNotifierProvider.autoDispose
    .family<RadioController, Json?, String>(RadioController.new);

class RadioController extends AutoDisposeFamilyAsyncNotifier<Json?, String> {
  String get _path => '/radio/rooms/$arg/radio';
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
  const RadioBar(this.space, {super.key});
  final Space space;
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
    final fg = context.colors.ink;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: context.colors.panel,
          border: Border.all(color: _pink.withValues(alpha: .45)),
        ),
        child: Row(
          children: [
            AnimatedBuilder(
              animation: _eq,
              builder: (_, __) =>
                  _Equalizer(_eq.value, on ? _pink : Colors.grey),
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
                  leading: const Icon(Icons.graphic_eq, color: _pink),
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
