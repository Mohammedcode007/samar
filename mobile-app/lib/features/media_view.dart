import 'dart:async';
import 'dart:math' as math;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../core/theme.dart';

/// A file on this phone (an opened encrypted one) or an address on the internet.
VideoPlayerController playerFor(String url) => url.startsWith('/')
    ? VideoPlayerController.file(File(url))
    : VideoPlayerController.networkUrl(Uri.parse(url));

/// Full screen video.
class VideoScreen extends StatefulWidget {
  const VideoScreen(this.url, {super.key});
  final String url;
  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  late final VideoPlayerController _c = playerFor(widget.url);
  Object? _error;

  @override
  void initState() {
    super.initState();
    _c.initialize().then(
      (_) {
        if (!mounted) return;
        setState(() {});
        _c.play();
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = e);
      },
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: Center(
      child: _error != null
          ? const Icon(Icons.error_outline, color: Colors.white, size: 48)
          : !_c.value.isInitialized
          ? const CircularProgressIndicator()
          : GestureDetector(
              onTap: () =>
                  setState(() => _c.value.isPlaying ? _c.pause() : _c.play()),
              child: AspectRatio(
                aspectRatio: _c.value.aspectRatio,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    VideoPlayer(_c),
                    if (!_c.value.isPlaying)
                      const Icon(
                        Icons.play_circle,
                        color: Colors.white,
                        size: 72,
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: VideoProgressIndicator(_c, allowScrubbing: true),
                    ),
                  ],
                ),
              ),
            ),
    ),
  );
}

/// A voice note or a sound file in a message: a round button that breathes while it plays, a wave that fills as
/// it goes and dances where it is now, a tap or a drag on the wave to jump, and the speed (1×, 1.5×, 2×).
class AudioTile extends StatefulWidget {
  const AudioTile(
    this.url, {
    super.key,
    required this.color,
    this.seconds,
    this.voice = true,
  });
  final String url;
  final Color color;
  final double? seconds;
  final bool voice;
  @override
  State<AudioTile> createState() => _AudioTileState();
}

class _AudioTileState extends State<AudioTile>
    with SingleTickerProviderStateMixin {
  static _AudioTileState? _playing;
  static const _speeds = [1.0, 1.5, 2.0];
  VideoPlayerController? _c;
  bool _failed = false, _loading = false;
  int _speed = 0;
  late final _beat = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  /// The shape of the wave: the same for the same file, so a note always looks like itself.
  late final List<double> _wave = () {
    var h = 0;
    for (final c in widget.url.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final r = math.Random(h);
    return [
      for (var i = 0; i < 34; i++)
        (.25 +
                .75 *
                    (math.sin(i * .55 + r.nextDouble()) * .5 + .5) *
                    (.55 + .45 * r.nextDouble()))
            .clamp(.18, 1.0),
    ];
  }();

  void _changed() {
    if (!mounted) return;
    final playing = _c?.value.isPlaying ?? false;
    if (playing && !_beat.isAnimating && !context.still)
      _beat.repeat(reverse: true);
    if (!playing && _beat.isAnimating) _beat.stop();
    setState(() {});
  }

  Future<VideoPlayerController?> _ready() async {
    final c = _c;
    if (c != null) return c;
    setState(() => _loading = true);
    if (widget.url.isEmpty) return null; // still arriving
    final made = playerFor(widget.url);
    try {
      await made.initialize();
      made.addListener(_changed);
      await made.setPlaybackSpeed(_speeds[_speed]);
      if (!mounted) {
        made.dispose();
        return null;
      }
      setState(() {
        _c = made;
        _loading = false;
      });
      return made;
    } catch (_) {
      made.dispose();
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
      return null;
    }
  }

  Future<void> _toggle() async {
    final c = await _ready();
    if (c == null) return;
    if (c.value.isPlaying) return c.pause();
    // Only one note plays at a time.
    if (_playing != this) _playing?._c?.pause();
    _playing = this;
    if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
    HapticFeedback.selectionClick();
    await c.play();
  }

  Future<void> _seek(double fraction) async {
    final c = await _ready();
    if (c == null) return;
    final total = c.value.duration;
    await c.seekTo(total * fraction.clamp(0.0, 1.0));
    if (!c.value.isPlaying) {
      if (_playing != this) _playing?._c?.pause();
      _playing = this;
      await c.play();
    }
  }

  void _nextSpeed() {
    setState(() => _speed = (_speed + 1) % _speeds.length);
    _c?.setPlaybackSpeed(_speeds[_speed]);
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    _c?.removeListener(_changed);
    _c?.dispose();
    _beat.dispose();
    super.dispose();
  }

  String _clock(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final v = _c?.value;
    final total = v != null && v.isInitialized
        ? v.duration
        : Duration(seconds: (widget.seconds ?? 0).round());
    final at = v?.position ?? Duration.zero;
    final playing = v?.isPlaying ?? false;
    final done = total == Duration.zero
        ? 0.0
        : (at.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final color = widget.color;
    final accent = context.colors.accent;
    return SizedBox(
      width: 250,
      child: Row(
        children: [
          // The button: a ring that breathes with the sound while it plays.
          AnimatedBuilder(
            animation: _beat,
            builder: (context, child) => Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  if (playing)
                    BoxShadow(
                      color: accent.withAlpha((90 + 80 * _beat.value).round()),
                      blurRadius: 6 + 10 * _beat.value,
                      spreadRadius: 1 + 3 * _beat.value,
                    ),
                ],
              ),
              child: child,
            ),
            child: Material(
              shape: const CircleBorder(),
              color: accent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _failed ? null : _toggle,
                child: Center(
                  child: _loading
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        )
                      : Icon(
                          _failed
                              ? Icons.error_outline
                              : playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    double fraction(Offset p) {
                      final x = p.dx / box.maxWidth;
                      // The wave runs with the text: from the right in Arabic.
                      return Directionality.of(context) == TextDirection.rtl
                          ? 1 - x
                          : x;
                    }

                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: _failed
                          ? null
                          : (d) => _seek(fraction(d.localPosition)),
                      onHorizontalDragUpdate: _failed
                          ? null
                          : (d) => _seek(fraction(d.localPosition)),
                      child: AnimatedBuilder(
                        animation: _beat,
                        builder: (context, _) => CustomPaint(
                          size: Size(box.maxWidth, 34),
                          painter: _WavePainter(
                            _wave,
                            done,
                            playing ? _beat.value : 0,
                            played: color,
                            rest: color.withAlpha(80),
                            rtl:
                                Directionality.of(context) == TextDirection.rtl,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (widget.voice)
                      Icon(Icons.mic, size: 13, color: color.withAlpha(180)),
                    const SizedBox(width: 3),
                    Text(
                      _clock(at > Duration.zero ? at : total),
                      textDirection: TextDirection.ltr,
                      style: context.text.labelSmall?.copyWith(color: color),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: _nextSpeed,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: color.withAlpha(120)),
                        ),
                        child: Text(
                          '${_speeds[_speed] == 1.5 ? '1.5' : _speeds[_speed].round()}×',
                          textDirection: TextDirection.ltr,
                          style: context.text.labelSmall?.copyWith(
                            color: color,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter(
    this.wave,
    this.done,
    this.beat, {
    required this.played,
    required this.rest,
    required this.rtl,
  });
  final List<double> wave;
  final double done, beat;
  final Color played, rest;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final n = wave.length;
    final step = size.width / n;
    final bar = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(2, step * .55);
    final now = done * n;
    for (var i = 0; i < n; i++) {
      // Bars near the moment that plays now rise and fall with the beat.
      final near = beat == 0 ? 0.0 : math.max(0, 1 - (i - now).abs() / 3);
      final h =
          (wave[i] + near * .35 * (i.isEven ? beat : 1 - beat)).clamp(
            .15,
            1.2,
          ) *
          size.height *
          .82;
      final x = rtl ? size.width - (i + .5) * step : (i + .5) * step;
      bar.color = i < now ? played : rest;
      canvas.drawLine(
        Offset(x, size.height / 2 - h / 2),
        Offset(x, size.height / 2 + h / 2),
        bar,
      );
    }
    // The point where it plays now.
    final px = rtl ? size.width - done * size.width : done * size.width;
    canvas.drawCircle(
      Offset(px, size.height / 2),
      4.5,
      Paint()..color = played,
    );
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.done != done || old.beat != beat || old.played != played;
}
