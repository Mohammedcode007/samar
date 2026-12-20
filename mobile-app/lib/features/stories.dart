import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'composer.dart';
import 'report_sheet.dart';

typedef StoryGroup = ({
  UserCard user,
  bool allSeen,
  bool muted,
  List<Json> stories,
});

final storiesProvider = FutureProvider.autoDispose<List<StoryGroup>>((
  ref,
) async {
  ref.watch(myIdProvider);
  listenLive(ref, (e) {
    if (e.name == 'story:new') ref.invalidateSelf();
  }, onReconnect: ref.invalidateSelf);
  return mapList(
    await ref.read(apiProvider).get('/stories/feed'),
    (j) => (
      user: UserCard.fromJson(asJson(j['user'])),
      allSeen: j['allSeen'] as bool,
      muted: j['muted'] as bool,
      stories: mapList(j['stories'], (s) => s),
    ),
  );
});

class StoriesBar extends ConsumerWidget {
  const StoriesBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final me = ref.watch(meProvider);
    final groups =
        ref.watch(storiesProvider).valueOrNull ?? const <StoryGroup>[];
    if (me == null) return const SizedBox.shrink();
    final mine = groups.where((g) => g.user.id == me.id).firstOrNull;
    final others = groups.where((g) => g.user.id != me.id && !g.muted).toList();
    Widget item(Widget face, String label, VoidCallback onTap) => InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: SizedBox(
        width: 64,
        child: Column(
          children: [
            face,
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall,
            ),
          ],
        ),
      ),
    );
    void open(int index) => Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) =>
                StoryViewer([if (mine != null) mine, ...others], start: index),
          ),
        )
        .then((_) => ref.invalidate(storiesProvider));

    return SizedBox(
      height:
          92 *
          MediaQuery.textScalerOf(context)
              .scale(1.0)
              .clamp(1.0, 1.4)
              .toDouble(),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        children: [
          item(
            Stack(
              children: [
                Avatar(
                  name: me.displayName,
                  url: me.avatarUrl,
                  size: 50,
                  story: mine != null,
                ),
                PositionedDirectional(
                  bottom: 0,
                  end: 0,
                  child: CircleAvatar(
                    radius: 9,
                    backgroundColor: context.colors.accent,
                    child: Icon(
                      Icons.add,
                      size: 13,
                      color: context.colors.onAccent,
                    ),
                  ),
                ),
              ],
            ),
            s('myStory'),
            () async {
              if (mine == null) {
                await context.push('/new-story');
                return;
              }
              final pick = await choose<String>(context, [
                (value: 'view', label: s('viewMine'), icon: Icons.visibility),
                (value: 'new', label: s('newStory'), icon: Icons.add),
              ]);
              if (!context.mounted) return;
              if (pick == 'view') open(0);
              if (pick == 'new') await context.push('/new-story');
            },
          ),
          for (final (i, g) in others.indexed)
            item(
              Avatar(
                name: g.user.displayName,
                url: g.user.avatarUrl,
                size: 50,
                story: !g.allSeen,
              ),
              g.user.displayName,
              () => open(i + (mine == null ? 0 : 1)),
            ),
        ],
      ),
    );
  }
}

class StoryViewer extends ConsumerStatefulWidget {
  const StoryViewer(this.groups, {super.key, this.start = 0});
  final List<StoryGroup> groups;
  final int start;
  @override
  ConsumerState<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends ConsumerState<StoryViewer>
    with SingleTickerProviderStateMixin {
  late int _g = widget.start;
  late int _i = _firstNew(_g);
  late final AnimationController _bar = AnimationController(vsync: this)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
  VideoPlayerController? _video;

  int _firstNew(int g) {
    final i = widget.groups[g].stories.indexWhere((s) => s['seen'] != true);
    return i < 0 ? 0 : i;
  }

  StoryGroup get _group => widget.groups[_g];
  Json get _story => _group.stories[_i];
  bool get _mine => _group.user.id == ref.read(myIdProvider);
  Api get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _bar.dispose();
    _video?.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    _bar.stop();
    _bar.value = 0;
    _video?.dispose();
    _video = null;
    final story = _story;
    if (!_mine) _api.post('/stories/${story['id']}/view').ignore();
    var length = const Duration(seconds: 6);
    if (story['type'] == 'video' && story['media'] != null) {
      final v = VideoPlayerController.networkUrl(
        Uri.parse(asJson(story['media'])['url'] as String),
      );
      _video = v;
      try {
        await v.initialize();
      } catch (_) {
        // Shown as an empty story; the bar moves on.
      }
      if (!mounted || _video != v) return;
      if (v.value.isInitialized) {
        length = v.value.duration;
        v.play().ignore();
      }
    }
    if (!mounted) return;
    setState(() {});
    _bar.duration = length;
    _bar.forward(from: 0).ignore();
  }

  void _next() {
    if (_i + 1 < _group.stories.length) {
      _i++;
    } else if (_g + 1 < widget.groups.length) {
      _g++;
      _i = _firstNew(_g);
    } else {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
    _show();
  }

  void _back() {
    if (_i > 0) {
      _i--;
    } else if (_g > 0) {
      _g--;
      _i = 0;
    }
    setState(() {});
    _show();
  }

  void _pause() {
    _bar.stop();
    _video?.pause();
  }

  void _resume() {
    if (!mounted) return;
    _bar.forward().ignore();
    _video?.play();
  }

  Future<void> _whilePaused(Future<void> Function() run) async {
    _pause();
    await run();
    _resume();
  }

  Future<void> _reply() => _whilePaused(() async {
    final text = await askText(context, context.s('replyStory'));
    if (text == null || !mounted) return;
    await attempt(
      context,
      () => _api.post('/stories/${_story['id']}/reply', {
        'text': text,
        'clientId': newClientId(),
      }),
      done: context.s('sent'),
    );
  });

  Future<void> _menu() => _whilePaused(() async {
    final s = context.s;
    final id = _story['id'] as String;
    final pick = await choose<String>(context, [
      if (_mine) ...[
        (value: 'viewers', label: s('viewers'), icon: Icons.visibility),
        (
          value: 'highlight',
          label: s(_story['highlight'] == null ? 'highlight' : 'unhighlight'),
          icon: Icons.star_border,
        ),
        (value: 'delete', label: s('delete'), icon: Icons.delete_outline),
      ] else ...[
        (
          value: 'mute',
          label: s('muteStories'),
          icon: Icons.volume_off_outlined,
        ),
        (value: 'report', label: s('report'), icon: Icons.flag_outlined),
      ],
    ]);
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'viewers':
        await showModalBottomSheet<void>(
          context: context,
          builder: (context) => PagedList<Json>(
            path: '/stories/$id/viewers',
            parse: (j) => j,
            empty: s('noViewers'),
            builder: (context, v, _) => PersonTile(
              UserCard.fromJson(asJson(v['user'])),
              trailing: Text(
                v['reaction'] as String? ?? '',
                style: const TextStyle(fontSize: 22),
              ),
            ),
          ),
        );
      case 'highlight':
        final name = _story['highlight'] == null
            ? await askText(context, s('highlightName'), maxLength: 40)
            : null;
        if (_story['highlight'] == null && name == null || !mounted) return;
        await attempt(
          context,
          () => _api.patch('/stories/$id', {'highlight': name}),
          done: s('saved'),
        );
      case 'delete':
        final ok = await attempt(context, () => _api.delete('/stories/$id'));
        if (ok && mounted) Navigator.of(context).pop();
      case 'mute':
        final ok = await attempt(
          context,
          () => _api.put('/stories/mutes/${_group.user.id}'),
        );
        if (ok && mounted) Navigator.of(context).pop();
      case 'report':
        await showReport(context, targetType: 'story', targetId: id);
    }
  });

  @override
  Widget build(BuildContext context) {
    final story = _story;
    final media = story['media'] == null ? null : asJson(story['media']);
    final background = story['background'] == null
        ? null
        : gradientOf(asJson(story['background']));
    final text = story['text'] as String;
    final link = story['link'] as String?;
    final v = _video;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (story['type'] == 'text')
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: background,
                  color: background == null ? context.colors.raised : null,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      text,
                      textAlign: TextAlign.center,
                      style: context.text.headlineMedium?.copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              )
            else if (v != null && v.value.isInitialized)
              Center(
                child: AspectRatio(
                  aspectRatio: v.value.aspectRatio,
                  child: VideoPlayer(v),
                ),
              )
            else if (media != null && story['type'] == 'image')
              CachedNetworkImage(
                imageUrl: media['url'] as String,
                fit: BoxFit.contain,
              )
            else
              const Center(child: CircularProgressIndicator()),
            LayoutBuilder(
              builder: (context, box) => Stack(
                children: [
                  for (final t in mapList(story['stickers'], (j) => j))
                    Positioned(
                      left: (t['x'] as num) * box.maxWidth - 36,
                      top: (t['y'] as num) * box.maxHeight - 36,
                      child: StickerView(
                        t['value'] as String,
                        size: 72.0 * (t['scale'] as num).toDouble(),
                      ),
                    ),
                ],
              ),
            ),
            // Tap the far side to go on, the near side to go back, hold to pause.
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _back,
                    onLongPressStart: (_) => _pause(),
                    onLongPressEnd: (_) => _resume(),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _next,
                    onLongPressStart: (_) => _pause(),
                    onLongPressEnd: (_) => _resume(),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _bar,
                      builder: (_, __) => Row(
                        children: [
                          for (var i = 0; i < _group.stories.length; i++)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: LinearProgressIndicator(
                                  value: i < _i
                                      ? 1
                                      : i == _i
                                      ? _bar.value
                                      : 0,
                                  color: Colors.white,
                                  backgroundColor: Colors.white.withAlpha(70),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        Avatar.of(_group.user, size: 36),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${_group.user.displayName}  ${context.time(DateTime.parse(story['createdAt'] as String).toLocal())}',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        IconButton(
                          tooltip: MaterialLocalizations.of(context)
                              .showMenuTooltip,
                          onPressed: _menu,
                          icon: const Icon(
                            Icons.more_vert,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          tooltip: context.s('cancel'),
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (story['type'] != 'text' && text.isNotEmpty)
                      ColoredBox(
                        color: Colors.black.withAlpha(130),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(
                            text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    if (link != null)
                      TextButton.icon(
                        onPressed: () =>
                            _whilePaused(() => openLink(context, link)),
                        icon: const Icon(Icons.link, color: Colors.white),
                        label: Text(
                          Uri.parse(link).host,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    if (_mine)
                      TextButton.icon(
                        onPressed: _menu,
                        icon: const Icon(Icons.visibility, color: Colors.white),
                        label: Text(
                          context.number(story['views'] as int? ?? 0),
                          style: const TextStyle(color: Colors.white),
                        ),
                      )
                    else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final e in quickReactions.take(4))
                            IconButton(
                              onPressed: () => attempt(
                                context,
                                () => _api.put(
                                  '/stories/${story['id']}/reaction',
                                  {'emoji': e},
                                ),
                                done: '$e ✓',
                              ),
                              icon: Text(
                                e,
                                style: const TextStyle(fontSize: 26),
                              ),
                            ),
                          IconButton(
                            tooltip: context.s('replyStory'),
                            onPressed: _reply,
                            icon: const Icon(Icons.reply, color: Colors.white),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const storyBackgrounds = [
  ['#0C1715', '#17694A'],
  ['#E0445C', '#8A5200'],
  ['#1B2A4A', '#4A86C5'],
  ['#3A1520', '#B0568F'],
  ['#8A5200', '#2A1A02'],
];

class NewStoryScreen extends ConsumerStatefulWidget {
  const NewStoryScreen({super.key});
  @override
  ConsumerState<NewStoryScreen> createState() => _NewStoryScreenState();
}

class _NewStoryScreenState extends ConsumerState<NewStoryScreen> {
  final _text = TextEditingController(), _link = TextEditingController();
  String? _path;
  bool _video = false, _close = false;
  int _background = 0;
  double? _progress;
  final _stickers = <({String value, double x, double y})>[];

  @override
  void dispose() {
    _text.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _pick(bool video) async {
    final picker = ImagePicker();
    final file = video
        ? await picker.pickVideo(
            source: ImageSource.gallery,
            maxDuration: const Duration(seconds: 60),
          )
        : await picker.pickImage(
            source: ImageSource.gallery,
            maxWidth: 1440,
            maxHeight: 2560,
            imageQuality: 86,
          );
    if (file != null) {
      setState(() {
        _path = file.path;
        _video = video;
      });
    }
  }

  Future<void> _publish() async {
    final api = ref.read(apiProvider);
    String? media;
    try {
      if (_path != null) {
        setState(() => _progress = 0);
        media = await api.upload(
          File(_path!),
          purpose: 'story',
          mime: fileMime(_path!) ?? (_video ? 'video/mp4' : 'image/jpeg'),
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
      }
      await api.post('/stories', {
        'type': _path == null
            ? 'text'
            : _video
            ? 'video'
            : 'image',
        'text': _text.text.trim(),
        if (_path == null)
          'background': {'colors': storyBackgrounds[_background]},
        if (media != null) 'mediaId': media,
        if (_link.text.trim().isNotEmpty) 'link': _link.text.trim(),
        'audience': _close ? 'close' : 'default',
        'stickers': [
          for (final s in _stickers) {'value': s.value, 'x': s.x, 'y': s.y},
        ],
      });
      ref.invalidate(storiesProvider);
      if (mounted) context.pop();
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final path = _path;
    return Scaffold(
      appBar: AppBar(title: Text(s('newStory'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AspectRatio(
            aspectRatio: 9 / 13,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LayoutBuilder(
                builder: (context, box) => Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: gradientOf({
                          'colors': storyBackgrounds[_background],
                        }),
                      ),
                    ),
                    if (path != null && !_video)
                      Image.file(File(path), fit: BoxFit.cover),
                    if (_video)
                      const Icon(Icons.movie, size: 64, color: Colors.white),
                    if (path == null)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _text.text,
                            textAlign: TextAlign.center,
                            style: context.text.headlineMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    for (final (i, t) in _stickers.indexed)
                      Positioned(
                        left: t.x * box.maxWidth - 36,
                        top: t.y * box.maxHeight - 36,
                        child: GestureDetector(
                          onPanUpdate: (d) => setState(
                            () => _stickers[i] = (
                              value: t.value,
                              x: (t.x + d.delta.dx / box.maxWidth)
                                  .clamp(0, 1)
                                  .toDouble(),
                              y: (t.y + d.delta.dy / box.maxHeight)
                                  .clamp(0, 1)
                                  .toDouble(),
                            ),
                          ),
                          onLongPress: () =>
                              setState(() => _stickers.removeAt(i)),
                          child: StickerView(t.value, size: 72),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.image_outlined, size: 18),
                label: Text(s('photo')),
                onPressed: () => _pick(false),
              ),
              ActionChip(
                avatar: const Icon(Icons.videocam_outlined, size: 18),
                label: Text(s('video')),
                onPressed: () => _pick(true),
              ),
              if (path == null)
                ActionChip(
                  avatar: const Icon(Icons.palette_outlined, size: 18),
                  label: Text(s('color')),
                  onPressed: () => setState(
                    () => _background =
                        (_background + 1) % storyBackgrounds.length,
                  ),
                )
              else
                ActionChip(
                  label: Text(s('removeMedia')),
                  onPressed: () => setState(() {
                    _path = null;
                    _video = false;
                  }),
                ),
              for (final e in const ['🌙', '🔥', '❤️', '😂'])
                ActionChip(
                  label: Text(e),
                  onPressed: _stickers.length >= 10
                      ? null
                      : () => setState(
                          () => _stickers.add((value: e, x: .5, y: .3)),
                        ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            maxLength: 500,
            minLines: 1,
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: s('storyText')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _link,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: s('linkOptional'),
              hintText: 'https://',
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s('closeOnly')),
            value: _close,
            onChanged: (v) => setState(() => _close = v),
          ),
          TextButton(
            onPressed: () => context.push('/close-friends'),
            child: Text(s('closeFriends')),
          ),
          if (_progress != null) LinearProgressIndicator(value: _progress),
          const SizedBox(height: 12),
          BusyButton(
            label: s('publish'),
            onPressed: path == null && _text.text.trim().isEmpty
                ? null
                : _publish,
          ),
        ],
      ),
    );
  }
}

class CloseFriendsScreen extends ConsumerStatefulWidget {
  const CloseFriendsScreen({super.key});
  @override
  ConsumerState<CloseFriendsScreen> createState() => _CloseFriendsState();
}

class _CloseFriendsState extends ConsumerState<CloseFriendsScreen> {
  Set<String>? _close;

  @override
  void initState() {
    super.initState();
    ref
        .read(apiProvider)
        .get('/stories/close-friends')
        .then(
          (list) {
            if (mounted) {
              setState(
                () => _close = {
                  for (final u in mapList(list, UserCard.fromJson)) u.id,
                },
              );
            }
          },
          onError: (Object _) {
            if (mounted) setState(() => _close = {});
          },
        );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.s('closeFriends'))),
    body: _close == null
        ? loader
        : PagedList<UserCard>(
            path: '/social/users/${ref.watch(myIdProvider)}/friends',
            parse: UserCard.fromJson,
            empty: context.s('noFriends'),
            builder: (context, u, _) => PersonTile(
              u,
              trailing: Switch(
                value: _close!.contains(u.id),
                onChanged: (on) => attempt(context, () async {
                  final path = '/stories/close-friends/${u.id}';
                  final api = ref.read(apiProvider);
                  on ? await api.put(path) : await api.delete(path);
                  if (mounted) {
                    setState(
                      () => on ? _close!.add(u.id) : _close!.remove(u.id),
                    );
                  }
                }),
              ),
            ),
          ),
  );
}

/// My ended stories; only I can open this list.
class StoryArchiveScreen extends ConsumerWidget {
  const StoryArchiveScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.s('storyArchive'))),
      body: PagedList<Json>(
        path: '/stories/archive',
        parse: (j) => j,
        empty: context.s('noStories'),
        builder: (context, story, remove) => ListTile(
          leading: const Icon(Icons.history),
          title: Text(
            (story['text'] as String).isEmpty
                ? context.s(story['type'] == 'image' ? 'photo' : 'video')
                : story['text'] as String,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${context.day(DateTime.parse(story['createdAt'] as String).toLocal())}، ${context.s('viewsN', {'n': context.number(story['views'] as int? ?? 0)})}',
          ),
          onTap: me == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => StoryViewer([
                      (
                        user: UserCard.fromJson(me.json),
                        allSeen: true,
                        muted: false,
                        stories: [story],
                      ),
                    ]),
                  ),
                ),
        ),
      ),
    );
  }
}
