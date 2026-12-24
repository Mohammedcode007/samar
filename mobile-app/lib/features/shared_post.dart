import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'bubble.dart' show directionOf;

/// Words in a post or a comment: @username and #tag stand out in their own colors and open what they name.
class RichPostText extends ConsumerStatefulWidget {
  const RichPostText(this.text, {super.key, this.style, this.maxLines});
  final String text;
  final TextStyle? style;
  final int? maxLines;
  @override
  ConsumerState<RichPostText> createState() => _RichPostTextState();
}

/// @name or #tag, after a space, the start or a punctuation mark.
final postWords = RegExp(
  r'(?<![\p{L}\p{N}_@#])([@#])([\p{L}\p{N}_.]{2,50})',
  unicode: true,
);

class _RichPostTextState extends ConsumerState<RichPostText> {
  final _taps = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _open(String mark, String word) async {
    if (mark == '#') {
      await context.push('/hashtag/${Uri.encodeComponent(word)}');
      return;
    }
    await attempt(context, () async {
      final found = asJson(
        await ref
            .read(apiProvider)
            .get('/users/by-username/${Uri.encodeComponent(word)}'),
      );
      if (mounted) await context.push('/users/${found['id']}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in postWords.allMatches(widget.text)) {
      if (m.start > at)
        spans.add(TextSpan(text: widget.text.substring(at, m.start)));
      final mark = m[1]!;
      final word = m[2]!;
      final tap = TapGestureRecognizer()..onTap = () => _open(mark, word);
      _taps.add(tap);
      spans.add(
        TextSpan(
          text: '$mark$word',
          recognizer: tap,
          style: TextStyle(
            color: mark == '@' ? c.accentText : c.warm,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      at = m.end;
    }
    if (at < widget.text.length)
      spans.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(
      TextSpan(children: spans),
      style: widget.style,
      textDirection: directionOf(widget.text),
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}

/// While writing: the last word starts with @, so people whose username fits are offered.
class MentionSuggestions extends ConsumerStatefulWidget {
  const MentionSuggestions(
    this.controller, {
    super.key,
    this.members,
    this.onPicked,
  });
  final TextEditingController controller;

  /// In a room or a group: its members list (e.g. /rooms/<id>/members), so only people there are offered.
  final String? members;
  final void Function(UserCard)? onPicked;
  @override
  ConsumerState<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends ConsumerState<MentionSuggestions> {
  String? _query;
  List<UserCard> _people = const [];
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  /// Where the cursor stands, or the end of the text.
  int get _end {
    final c = widget.controller;
    final at = c.selection.isValid ? c.selection.baseOffset : c.text.length;
    return at < 0 || at > c.text.length ? c.text.length : at;
  }

  String? get _word {
    final before = widget.controller.text.substring(0, _end);
    // In a room people often know the name, not the username, so a name also finds them there.
    final m = widget.members != null
        ? RegExp(
            r'(?:^|\s)@([\p{L}\p{N}_.]{1,30})$',
            unicode: true,
          ).firstMatch(before)
        : RegExp(r'(?:^|\s)@([A-Za-z0-9_.]{1,30})$').firstMatch(before);
    return m?[1];
  }

  Future<void> _changed() async {
    final q = _word;
    if (q == _query) return;
    _query = q;
    if (q == null) {
      if (_people.isNotEmpty) setState(() => _people = const []);
      return;
    }
    final n = ++_asked;
    try {
      final members = widget.members;
      final page = asJson(
        members != null
            ? await ref
                  .read(apiProvider)
                  .get(members, query: {'q': q, 'limit': 8})
            : await ref
                  .read(apiProvider)
                  .get('/users/search', query: {'q': '@$q', 'limit': 6}),
      );
      if (!mounted || n != _asked) return;
      setState(
        () => _people = members != null
            ? [
                for (final m in (page['items'] as List).map(asJson))
                  UserCard.fromJson(asJson(m['user'])),
              ]
            : mapList(page['items'], UserCard.fromJson),
      );
    } catch (_) {
      // Suggestions are a help, never in the way.
    }
  }

  void _pick(UserCard u) {
    final c = widget.controller;
    final end = _end;
    final start = c.text.substring(0, end).lastIndexOf('@');
    if (start < 0) return;
    c.text =
        '${c.text.substring(0, start)}@${u.username} ${c.text.substring(end)}';
    c.selection = TextSelection.collapsed(
      offset: start + u.username.length + 2,
    );
    setState(() => _people = const []);
    widget.onPicked?.call(u);
  }

  @override
  Widget build(BuildContext context) {
    if (_people.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final u in _people)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ActionChip(
                avatar: Avatar.of(u, size: 22),
                label: Text(
                  widget.members != null ? u.displayName : '@${u.username}',
                ),
                onPressed: () => _pick(u),
              ),
            ),
        ],
      ),
    );
  }
}

/// A post someone sent into a chat or a room, as it was then. A tap opens it.
class SharedPostCard extends StatelessWidget {
  const SharedPostCard(this.post, {super.key, this.color});
  final Json post;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final author = asJson(post['author'] ?? const {});
    final image = post['imageUrl'] as String?;
    final text = post['text'] as String? ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => context.push('/tweets/${post['id']}'),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        decoration: BoxDecoration(
          color: c.canvas.withAlpha(120),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (image != null)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: CachedNetworkImage(imageUrl: image, fit: BoxFit.cover),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.dynamic_feed_outlined,
                        size: 16,
                        color: c.accentText,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '${author['name'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.labelLarge?.copyWith(
                            color: color,
                          ),
                        ),
                      ),
                      if (post['video'] == true) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.play_circle_outline, size: 16, color: c.dim),
                      ],
                    ],
                  ),
                  if (text.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    RichPostText(
                      text,
                      maxLines: 5,
                      style: context.text.bodyMedium?.copyWith(color: color),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    context.s('openPost'),
                    style: context.text.labelSmall?.copyWith(
                      color: c.accentText,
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

/// Send a public post to a friend in private, or into a room I am inside now.
Future<void> sharePost(
  BuildContext context,
  WidgetRef ref,
  String postId,
) async {
  final s = context.s;
  final api = ref.read(apiProvider);
  final where = await choose<String>(context, [
    (value: 'friend', label: s('share.friend'), icon: Icons.person_outline),
    (value: 'room', label: s('share.room'), icon: Icons.forum_outlined),
  ], title: s('share'));
  if (where == null || !context.mounted) return;
  if (where == 'friend') {
    final me = ref.read(myIdProvider);
    List<UserCard> friends = const [];
    final ok = await attempt(context, () async {
      final page = asJson(
        await api.get('/social/users/$me/friends', query: {'limit': 100}),
      );
      friends = mapList(page['items'], UserCard.fromJson);
    });
    if (!ok || !context.mounted) return;
    if (friends.isEmpty) return toast(context, s('noFriendsYet'));
    final pick = await choose<String>(context, [
      for (final f in friends) (value: f.id, label: f.displayName, icon: null),
    ], title: s('share.friend'));
    if (pick == null || !context.mounted) return;
    await attempt(
      context,
      () => api.post('/tweets/$postId/share', {'userId': pick}),
      done: s('shared'),
    );
    return;
  }
  List<Json> rooms = const [];
  final ok = await attempt(context, () async {
    rooms = mapList(await api.get('/tweets/share/rooms'), (j) => j);
  });
  if (!ok || !context.mounted) return;
  if (rooms.isEmpty) return toast(context, s('share.noRoom'));
  final pick = await choose<String>(context, [
    for (final r in rooms)
      (value: r['id'] as String, label: r['name'] as String, icon: null),
  ], title: s('share.room'));
  if (pick == null || !context.mounted) return;
  await attempt(
    context,
    () => api.post('/tweets/$postId/share', {'roomId': pick}),
    done: s('shared'),
  );
}
