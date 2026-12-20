import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/theme.dart';

/// Full screen video.
class VideoScreen extends StatefulWidget {
  const VideoScreen(this.url, {super.key});
  final String url;
  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(
    Uri.parse(widget.url),
  );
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

/// A voice message or audio file inside a bubble. Starting one stops the other.
class AudioTile extends StatefulWidget {
  const AudioTile(this.url, {super.key, required this.color, this.seconds});
  final String url;
  final Color color;
  final double? seconds;
  @override
  State<AudioTile> createState() => _AudioTileState();
}

class _AudioTileState extends State<AudioTile> {
  static _AudioTileState? _playing;
  VideoPlayerController? _c;
  bool _failed = false;

  Future<void> _toggle() async {
    var c = _c;
    if (c != null && c.value.isPlaying) {
      await c.pause();
      return;
    }
    if (_playing != this) _playing?._c?.pause();
    _playing = this;
    try {
      if (c == null) {
        c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
        c.addListener(() {
          if (mounted) setState(() {});
        });
        setState(() => _c = c);
        await c.initialize();
      }
      if (c.value.position >= c.value.duration) await c.seekTo(Duration.zero);
      await c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    if (_playing == this) _playing = null;
    _c?.dispose();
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
    return SizedBox(
      width: 220,
      child: Row(
        children: [
          IconButton(
            onPressed: _failed ? null : _toggle,
            icon: Icon(
              _failed
                  ? Icons.error_outline
                  : v?.isPlaying == true
                  ? Icons.pause
                  : Icons.play_arrow,
              color: widget.color,
            ),
          ),
          Expanded(
            child: LinearProgressIndicator(
              value: total == Duration.zero
                  ? 0
                  : (at.inMilliseconds / total.inMilliseconds)
                        .clamp(0, 1)
                        .toDouble(),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _clock(at > Duration.zero ? at : total),
            textDirection: TextDirection.ltr,
            style: context.text.labelSmall?.copyWith(color: widget.color),
          ),
        ],
      ),
    );
  }
}
