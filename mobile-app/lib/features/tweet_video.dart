import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/models.dart';
import 'media_view.dart';

/// A video in a post. Its picture and its length show first; a tap plays it right there, without sound until
/// the person turns it on, and the corner button opens it on the whole screen.
class TweetVideo extends StatefulWidget {
  const TweetVideo(this.media, {super.key, this.alone = true});
  final MediaFile media;

  /// The only file of the post, so it has room for its controls.
  final bool alone;
  @override
  State<TweetVideo> createState() => _TweetVideoState();
}

class _TweetVideoState extends State<TweetVideo> {
  VideoPlayerController? _c;
  bool _loading = false, _failed = false, _muted = true;

  Future<void> _play() async {
    final c = _c;
    if (c != null) {
      setState(() => c.value.isPlaying ? c.pause() : c.play());
      return;
    }
    setState(() => _loading = true);
    final made = VideoPlayerController.networkUrl(Uri.parse(widget.media.url));
    try {
      await made.initialize();
      await made.setLooping(true);
      await made.setVolume(0);
      if (!mounted) {
        made.dispose();
        return;
      }
      made.addListener(_changed);
      setState(() {
        _c = made;
        _loading = false;
      });
      await made.play();
    } catch (_) {
      made.dispose();
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c?.removeListener(_changed);
    _c?.dispose();
    super.dispose();
  }

  String _length(double seconds) {
    final s = seconds.round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final playing = c?.value.isPlaying ?? false;
    final duration = widget.media.duration;
    return GestureDetector(
      onTap: _failed ? null : _play,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (c != null && c.value.isInitialized)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: c.value.size.width,
                height: c.value.size.height,
                child: VideoPlayer(c),
              ),
            )
          else if (widget.media.thumbUrl != null)
            CachedNetworkImage(
              imageUrl: widget.media.thumbUrl!,
              fit: BoxFit.cover,
              errorWidget: (_, __, ___) => const SizedBox.shrink(),
            ),
          if (_loading)
            const Center(child: CircularProgressIndicator(color: Colors.white))
          else if (_failed)
            const Center(
              child: Icon(Icons.error_outline, color: Colors.white, size: 40),
            )
          else if (!playing)
            const Center(
              child: Icon(Icons.play_circle, color: Colors.white, size: 56),
            ),
          if (duration != null && !playing)
            PositionedDirectional(
              bottom: 8,
              start: 8,
              child: _Chip(_length(duration)),
            ),
          if (c != null && widget.alone) ...[
            PositionedDirectional(
              bottom: 4,
              end: 4,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Round(
                    icon: _muted ? Icons.volume_off : Icons.volume_up,
                    onTap: () {
                      _muted = !_muted;
                      c.setVolume(_muted ? 0 : 1);
                      setState(() {});
                    },
                  ),
                  _Round(
                    icon: Icons.fullscreen,
                    onTap: () {
                      c.pause();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => VideoScreen(widget.media.url),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 3,
                child: VideoProgressIndicator(c, allowScrubbing: false),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white, fontSize: 12),
    ),
  );
}

class _Round extends StatelessWidget {
  const _Round({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(3),
    child: Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    ),
  );
}
