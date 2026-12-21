import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'tweet_video.dart';
import 'composer.dart';
import 'report_sheet.dart';

class TweetTile extends ConsumerStatefulWidget {
  const TweetTile(this.tweet, {super.key, this.onRemoved, this.open = true});
  final Json tweet;
  final VoidCallback? onRemoved;

  /// Whether a tap opens the post; off on its own page.
  final bool open;
  @override
  ConsumerState<TweetTile> createState() => _TweetTileState();
}

class _TweetTileState extends ConsumerState<TweetTile> {
  late Json _t = widget.tweet;
  Api get _api => ref.read(apiProvider);

  /// Likes and reposts act on the original when this is a repost.
  Json get _post => _t['repostOf'] == null ? _t : asJson(_t['repostOf']);

  @override
  void didUpdateWidget(TweetTile old) {
    super.didUpdateWidget(old);
    if (old.tweet != widget.tweet) _t = widget.tweet;
  }

  void _change(Json change) => setState(() {
    final post = {..._post, ...change};
    _t = _t['repostOf'] == null ? post : {..._t, 'repostOf': post};
  });

  /// Shows the result at once and takes it back if the server refuses.
  Future<void> _toggle(String action, String flag, [String? counter]) async {
    final on = !(_post[flag] as bool);
    final id = _post['id'];
    final before = {flag: !on, if (counter != null) counter: _post[counter]};
    _change({
      flag: on,
      if (counter != null) counter: (_post[counter] as int) + (on ? 1 : -1),
    });
    final ok = await attempt(
      context,
      () => on
          ? _api.put('/tweets/$id/$action')
          : _api.delete('/tweets/$id/$action'),
    );
    if (!ok && mounted) _change(before);
  }

  Future<void> _menu() async {
    final s = context.s;
    final post = _post;
    final author = post['author'] == null
        ? null
        : UserCard.fromJson(asJson(post['author']));
    final mine = author?.id == ref.read(myIdProvider);
    final id = post['id'] as String;
    final pick = await choose<String>(context, [
      (value: 'quote', label: s('quote'), icon: Icons.format_quote),
      if (mine) ...[
        (value: 'edit', label: s('edit'), icon: Icons.edit_outlined),
        (value: 'pin', label: s('pinProfile'), icon: Icons.push_pin_outlined),
        (value: 'audience', label: s('audience'), icon: Icons.lock_outline),
        (value: 'delete', label: s('delete'), icon: Icons.delete_outline),
      ] else
        (value: 'report', label: s('report'), icon: Icons.flag_outlined),
    ]);
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'quote':
        context.push('/new-tweet?quote=$id');
      case 'report':
        await showReport(context, targetType: 'tweet', targetId: id);
      case 'pin':
        await attempt(
          context,
          () => _api.put('/tweets/$id/pin'),
          done: s('saved'),
        );
      case 'edit':
        final text = await askText(
          context,
          s('edit'),
          initial: post['text'] as String,
          maxLength: 5000,
          maxLines: 6,
        );
        if (text == null || !mounted) return;
        await attempt(
          context,
          () async =>
              _change(asJson(await _api.patch('/tweets/$id', {'text': text}))),
        );
      case 'audience':
        final a = await pickAudience(context, post['audience'] as String);
        if (a == null || !mounted) return;
        await attempt(
          context,
          () async =>
              _change(asJson(await _api.patch('/tweets/$id', {'audience': a}))),
        );
      case 'delete':
        if (!await confirm(context, s('delete'), s('deletePost')) || !mounted) {
          return;
        }
        if (await attempt(context, () => _api.delete('/tweets/$id'))) {
          widget.onRemoved?.call();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.colors;
    final post = _post;
    final reposter = _t['repostOf'] != null && _t['author'] != null
        ? UserCard.fromJson(asJson(_t['author']))
        : null;
    Widget action(
      IconData icon,
      String label,
      int? count,
      bool on,
      VoidCallback onTap,
    ) => TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: on ? c.accentText : c.dim),
      onPressed: onTap,
      icon: Icon(icon, size: 17, semanticLabel: s(label)),
      label: Text(count == null ? '' : context.number(count)),
    );
    final liked = post['liked'] as bool;
    return InkWell(
      onTap: widget.open ? () => context.push('/tweets/${post['id']}') : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (reposter != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  s('repostedBy', {'name': reposter.displayName}),
                  style: context.text.bodySmall,
                ),
              ),
            TweetBody(post, onMenu: _menu),
            if (_t['quote'] != null)
              Container(
                margin: const EdgeInsets.only(top: 8, bottom: 4),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: c.line),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: TweetBody(asJson(_t['quote'])),
              )
            else if (_t['unavailable'] == true)
              Text(s('postGone'), style: context.text.bodySmall),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                action(
                  Icons.mode_comment_outlined,
                  'comments',
                  post['comments'] as int,
                  false,
                  () => context.push('/tweets/${post['id']}'),
                ),
                action(
                  Icons.repeat,
                  'repost',
                  post['reposts'] as int,
                  post['reposted'] as bool,
                  () => _toggle('repost', 'reposted', 'reposts'),
                ),
                action(
                  liked ? Icons.favorite : Icons.favorite_border,
                  'like',
                  post['likes'] as int,
                  liked,
                  () => _toggle('like', 'liked', 'likes'),
                ),
                action(
                  post['bookmarked'] as bool
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                  'bookmark',
                  null,
                  post['bookmarked'] as bool,
                  () => _toggle('bookmark', 'bookmarked'),
                ),
              ],
            ),
            const Divider(),
          ],
        ),
      ),
    );
  }
}

class TweetBody extends StatelessWidget {
  const TweetBody(this.post, {super.key, this.onMenu});
  final Json post;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final author = post['author'] == null
        ? null
        : UserCard.fromJson(asJson(post['author']));
    final text = post['text'] as String;
    final media = mapList(post['media'], MediaFile.fromJson);
    final link = post['link'] as String? ?? firstLink(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (author != null)
              Expanded(
                child: InkWell(
                  onTap: () => context.push('/users/${author.id}'),
                  child: Row(
                    children: [
                      Avatar.of(author, size: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NameText.of(author),
                            Text(
                              [
                                context.when(
                                  DateTime.parse(post['createdAt'] as String)
                                      .toLocal(),
                                ),
                                if (post['edited'] == true) s('edited'),
                                if (post['audience'] != 'public')
                                  s('aud.${post['audience']}'),
                                if (post['location'] != null) post['location'],
                              ].join('، '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(child: Text(s('deletedUser'))),
            if (onMenu != null)
              IconButton(
                tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                onPressed: onMenu,
                icon: const Icon(Icons.more_horiz),
              ),
          ],
        ),
        if (text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              text,
              textDirection: directionOf(text),
              style: context.text.bodyLarge,
            ),
          ),
        if ((post['hashtags'] as List).isNotEmpty)
          Wrap(
            spacing: 6,
            children: [
              for (final h in post['hashtags'] as List)
                InkWell(
                  onTap: () => context.push(
                    '/hashtag/${Uri.encodeComponent(h as String)}',
                  ),
                  child: Text(
                    '#$h',
                    style: context.text.labelMedium?.copyWith(
                      color: context.colors.accentText,
                    ),
                  ),
                ),
            ],
          ),
        if (media.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: media.length == 1
                    ? (media.first.kind == 'video' ? 300 : 220)
                    : 150,
                child: Row(
                  children: [
                    for (final m in media)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(1),
                          child: InkWell(
                            onTap: () => showMedia(context, m),
                            child: m.kind == 'video'
                                ? TweetVideo(m, alone: media.length == 1)
                                : CachedNetworkImage(
                                    imageUrl: m.thumbUrl ?? m.url,
                                    fit: BoxFit.cover,
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (post['poll'] != null)
          PollView(asJson(post['poll']), color: context.colors.ink),
        if (link != null && media.isEmpty) LinkCard(link),
      ],
    );
  }
}

bool _isVideo(String path) => fileMime(path)?.startsWith('video/') ?? false;

Future<String?> pickAudience(BuildContext context, String now) =>
    choose<String>(
      context,
      [
        for (final (a, icon) in const [
          ('public', Icons.public),
          ('followers', Icons.rss_feed),
          ('friends', Icons.people_outline),
          ('private', Icons.lock_outline),
        ])
          (value: a, label: context.s('aud.$a'), icon: icon),
      ],
      title: context.s('audience'),
      selected: now,
    );

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.hashtag, this.userId});
  final String? hashtag, userId;
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  String _kind = 'new';
  int _version = 0;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.hashtag == null ? s('posts') : '#${widget.hashtag}'),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: s('newPost'),
        onPressed: () async {
          await context.push('/new-tweet');
          if (mounted) setState(() => _version++);
        },
        child: const Icon(Icons.edit_outlined),
      ),
      body: Column(
        children: [
          if (widget.hashtag == null && widget.userId == null)
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final k in const [
                    'new',
                    'following',
                    'friends',
                    'popular',
                    'recommended',
                    'featured',
                    'bookmarks',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(s('feed.$k')),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: PagedList<Json>(
              key: ValueKey('$_kind$_version'),
              path: '/tweets/feed',
              query: widget.userId != null
                  ? {'userId': widget.userId}
                  : widget.hashtag == null
                  ? {'kind': _kind}
                  : {'hashtag': widget.hashtag},
              parse: (j) => j,
              empty: s('noPosts'),
              builder: (context, t, remove) =>
                  TweetTile(t, key: ValueKey(t['id']), onRemoved: remove),
            ),
          ),
        ],
      ),
    );
  }
}

class TweetScreen extends ConsumerStatefulWidget {
  const TweetScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<TweetScreen> createState() => _TweetScreenState();
}

class _TweetScreenState extends ConsumerState<TweetScreen> {
  late final Future<dynamic> _tweet = ref
      .read(apiProvider)
      .get('/tweets/${widget.id}');
  final _text = TextEditingController();
  int _version = 0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final ok = await attempt(
      context,
      () => ref.read(apiProvider).post('/tweets/${widget.id}/comments', {
        'text': text,
      }),
    );
    if (ok && mounted) {
      _text.clear();
      setState(() => _version++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('post'))),
      body: FutureBuilder<dynamic>(
        future: _tweet,
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          if (!snap.hasData) return loader;
          final myId = ref.watch(myIdProvider);
          final tweet = asJson(snap.data);
          final own =
              tweet['author'] != null && asJson(tweet['author'])['id'] == myId;
          return Column(
            children: [
              Expanded(
                child: PagedList<Json>(
                  key: ValueKey(_version),
                  path: '/tweets/${widget.id}/comments',
                  parse: (j) => j,
                  lead: (_) => [
                    TweetTile(
                      tweet,
                      open: false,
                      onRemoved: () => Navigator.of(context).pop(),
                    ),
                  ],
                  empty: s('noComments'),
                  builder: (context, c, remove) {
                    final a = c['author'] == null
                        ? null
                        : UserCard.fromJson(asJson(c['author']));
                    return ListTile(
                      leading: a == null ? null : Avatar.of(a, size: 34),
                      title: a == null
                          ? Text(s('deletedUser'))
                          : NameText.of(a, style: context.text.labelLarge),
                      subtitle: Text(
                        c['text'] as String,
                        style: context.text.bodyMedium,
                      ),
                      onLongPress: () async {
                        final mine = a?.id == myId;
                        final pick = await choose<String>(context, [
                          if (mine || own)
                            (
                              value: 'delete',
                              label: s('delete'),
                              icon: Icons.delete_outline,
                            ),
                          if (!mine)
                            (
                              value: 'report',
                              label: s('report'),
                              icon: Icons.flag_outlined,
                            ),
                        ]);
                        if (!context.mounted) return;
                        if (pick == 'report') {
                          await showReport(
                            context,
                            targetType: 'comment',
                            targetId: c['id'] as String,
                          );
                        }
                        if (pick == 'delete' && context.mounted) {
                          if (await attempt(
                            context,
                            () => ref
                                .read(apiProvider)
                                .delete(
                                  '/tweets/${widget.id}/comments/${c['id']}',
                                ),
                          )) {
                            remove();
                          }
                        }
                      },
                    );
                  },
                ),
              ),
              Material(
                color: context.colors.panel,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _text,
                            minLines: 1,
                            maxLines: 4,
                            decoration: InputDecoration(
                              hintText: s('writeComment'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          tooltip: s('send'),
                          onPressed: _send,
                          icon: const Icon(Icons.send),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class NewTweetScreen extends ConsumerStatefulWidget {
  const NewTweetScreen({super.key, this.quote});
  final String? quote;
  @override
  ConsumerState<NewTweetScreen> createState() => _NewTweetScreenState();
}

class _NewTweetScreenState extends ConsumerState<NewTweetScreen> {
  final _text = TextEditingController();
  final _files = <XFile>[];
  Json? _poll;
  String _audience = 'public';
  double? _progress;
  late final Future<dynamic> _right = ref
      .read(apiProvider)
      .get('/tweets/privilege');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final api = ref.read(apiProvider);
    try {
      final ids = <String>[];
      for (final f in _files) {
        ids.add(
          await api.upload(
            File(f.path),
            purpose: 'tweet',
            mime: fileMime(f.path) ?? imageMime(f.path),
            onProgress: (p) {
              if (mounted) {
                setState(() => _progress = (ids.length + p) / _files.length);
              }
            },
          ),
        );
      }
      await api.post('/tweets', {
        'text': _text.text.trim(),
        'mediaIds': ids,
        'audience': _audience,
        if (_poll != null) 'poll': _poll,
        if (widget.quote != null) 'quote': widget.quote,
      });
      if (mounted) context.pop();
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('newPost'))),
      body: FutureBuilder<dynamic>(
        future: _right,
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(errorText(context, snap.error!));
          if (!snap.hasData) return loader;
          if (asJson(snap.data)['tier'] == null) {
            return EmptyState(
              s('needPass'),
              action: s('getPass'),
              onAction: () =>
                  context.push('/store/products?category=publishing'),
            );
          }
          final empty =
              _text.text.trim().isEmpty && _files.isEmpty && _poll == null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: _text,
                autofocus: true,
                minLines: 4,
                maxLines: 12,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(hintText: s('whatsUp')),
              ),
              const SizedBox(height: 12),
              if (_files.isNotEmpty)
                SizedBox(
                  height: 110,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final f in _files)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: InkWell(
                            onTap: () => setState(() => _files.remove(f)),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: _isVideo(f.path)
                                  ? Container(
                                      width: 110,
                                      color: Colors.black87,
                                      child: const Icon(
                                        Icons.videocam,
                                        color: Colors.white,
                                        size: 40,
                                      ),
                                    )
                                  : Image.file(
                                      File(f.path),
                                      width: 110,
                                      fit: BoxFit.cover,
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              if (_poll != null)
                ListTile(
                  leading: const Icon(Icons.poll_outlined),
                  title: Text(_poll!['question'] as String),
                  trailing: IconButton(
                    tooltip: s('discard'),
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _poll = null),
                  ),
                ),
              if (widget.quote != null)
                Text(s('quoting'), style: context.text.bodySmall),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.image_outlined, size: 18),
                    label: Text(s('photo')),
                    onPressed: _files.length >= 4
                        ? null
                        : () async {
                            final f = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 2048,
                              maxHeight: 2048,
                              imageQuality: 86,
                            );
                            if (f != null) setState(() => _files.add(f));
                          },
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.videocam_outlined, size: 18),
                    label: Text(s('video')),
                    onPressed:
                        _files.length >= 4 ||
                            _files.any((f) => _isVideo(f.path))
                        ? null
                        : () async {
                            final f = await ImagePicker().pickVideo(
                              source: ImageSource.gallery,
                              maxDuration: const Duration(minutes: 3),
                            );
                            if (f == null) return;
                            if (fileMime(f.path)?.startsWith('video/') !=
                                true) {
                              if (context.mounted)
                                toast(context, s('videoKind'));
                              return;
                            }
                            setState(() => _files.add(f));
                          },
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.poll_outlined, size: 18),
                    label: Text(s('poll')),
                    onPressed: () async {
                      final p = await showModalBottomSheet<Json>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => const PollSheet(),
                      );
                      if (p != null) setState(() => _poll = p);
                    },
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.lock_outline, size: 18),
                    label: Text(s('aud.$_audience')),
                    onPressed: () async {
                      final a = await pickAudience(context, _audience);
                      if (a != null) setState(() => _audience = a);
                    },
                  ),
                ],
              ),
              if (_progress != null) LinearProgressIndicator(value: _progress),
              const SizedBox(height: 16),
              BusyButton(
                label: s('publish'),
                onPressed: empty ? null : _publish,
              ),
            ],
          );
        },
      ),
    );
  }
}
