import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'together.dart';

/// A song someone asked for in the room ("شغل …"): its picture, its name, who asked, and whether the room's
/// player plays it now (with bars that dance), waits in the queue, or already played.
class SongCard extends ConsumerWidget {
  const SongCard(this.message, {super.key});
  final Message message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final song = message.song ?? const {};
    final watch = ref.watch(watchProvider(message.conversationId)).valueOrNull;
    final video = song['video'] as String? ?? '';
    final now =
        watch != null && watch['video'] == video && watch['song'] != null;
    final place = song['place'] as int? ?? 0;
    final thumb = song['thumb'] as String?;
    final c = context.colors;
    final seconds = song['seconds'] as int? ?? 0;
    final mine = song['byId'] == ref.read(myIdProvider);
    final canSkip = now && mine; // the staff skip from the player above
    return Center(
      child: Container(
        width: math.min(330, MediaQuery.sizeOf(context).width - 40),
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: [
              Color.alphaBlend(const Color(0x33E5484D), c.panel),
              Color.alphaBlend(const Color(0x22B04FD8), c.panel),
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: now ? const Color(0xFFE5484D) : c.line,
            width: now ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.square(
                dimension: 64,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (thumb != null)
                      CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover)
                    else
                      ColoredBox(color: c.raised),
                    if (now)
                      const ColoredBox(
                        color: Color(0x66000000),
                        child: Center(child: _Bars()),
                      )
                    else
                      const Center(
                        child: Icon(
                          Icons.music_note_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song['title'] as String? ?? message.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.titleSmall?.copyWith(color: c.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if ((song['channel'] as String? ?? '').isNotEmpty)
                        song['channel'] as String,
                      if (seconds > 0)
                        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall?.copyWith(color: c.dim),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s('song.by', {'name': song['byName'] as String? ?? ''}),
                    style: context.text.labelMedium?.copyWith(
                      color: c.accentText,
                    ),
                  ),
                  Text(
                    now
                        ? s('song.now')
                        : place > 0
                        ? s('song.queued', {'n': context.number(place)})
                        : s('song.played'),
                    style: context.text.labelSmall?.copyWith(
                      color: now ? const Color(0xFFE5484D) : c.dim,
                      fontWeight: now ? FontWeight.w700 : null,
                    ),
                  ),
                ],
              ),
            ),
            if (canSkip)
              IconButton(
                tooltip: s('song.skip'),
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: () => attempt(
                  context,
                  () => ref
                      .read(apiProvider)
                      .post('/music/rooms/${message.conversationId}/skip'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Four bars that jump like a music meter.
class _Bars extends StatefulWidget {
  const _Bars();
  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    builder: (context, _) => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 4; i++)
          Container(
            width: 5,
            margin: const EdgeInsets.symmetric(horizontal: 1.5),
            height:
                8 +
                20 *
                    (math
                                .sin(
                                  _t.value * math.pi * 2 * (2 + i * .7) +
                                      i * 1.3,
                                )
                                .abs() *
                            .85 +
                        .15),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    ),
  );
}
