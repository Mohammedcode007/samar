import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'chats_screen.dart';

// ---------- Bonds ----------
/// Bonds of a person; an empty id means mine, with the ones that wait for an answer.
final bondsProvider = FutureProvider.autoDispose.family<List<Json>, String>((
  ref,
  id,
) async {
  listenLive(ref, (e) {
    if (e.name == 'bond:update') ref.invalidateSelf();
  });
  return mapList(
    await ref
        .read(apiProvider)
        .get('/together/bonds${id.isEmpty ? '' : '/$id'}'),
    (j) => j,
  );
});
const _bondIcons = {'duo': '💞', 'friends': '🤝', 'siblings': '🫂'};

/// Two pictures held together by a beating heart.
class BondPair extends StatelessWidget {
  const BondPair(this.a, this.b, this.kind, {super.key, this.size = 54});
  final UserCard a, b;
  final String kind;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size * 2.1,
    height: size * 1.25,
    child: Stack(
      alignment: Alignment.center,
      children: [
        FxPaint((c, box, t) {
          final y = box.height / 2, r = size * .56;
          final rgb = switch (kind) {
            'duo' => 0xE5588F,
            'siblings' => 0x6FD6A0,
            _ => 0x5FB8F0,
          };
          for (final x in [box.width * .28, box.width * .72]) {
            c.glow(x, y, r * 1.2, r * 1.2, rgb, .4);
            c.ring(x, y, r, 3, [rgb, 0xFFFFFF, 0xF8DE9A, rgb], t * 1.5, 1);
          }
        }, size: Size(size * 2.1, size * 1.25)),
        Positioned(
          left: size * .09,
          child: Avatar.of(a, size: size),
        ),
        Positioned(
          right: size * .09,
          child: Avatar.of(b, size: size),
        ),
        FxPaint((c, box, t) {
          final beat = 1 + .14 * math.pow(math.sin(t * 3.4).abs(), 6);
          final m = box.width / 2;
          c.shape(FxShape.heart, m, m + 1, m * .8 * beat, 0, 1, 0x7A1030, .8);
          c.shape(FxShape.heart, m, m, m * .74 * beat, 0, 1, 0xE5588F, 1);
          c.glow(m - 3, m - 4, 5, 4, 0xFFFFFF, .7);
        }, size: Size.square(size * .46)),
      ],
    ),
  );
}

/// On a profile: who this person is bound to.
class BondsRow extends ConsumerWidget {
  const BondsRow(this.user, {super.key, this.mine = false});
  final UserCard user;
  final bool mine;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final bonds = ref.watch(bondsProvider(user.id)).valueOrNull ?? const [];
    if (bonds.isEmpty && !mine) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Section(
          s('bonds'),
          action: mine
              ? TextButton(
                  onPressed: () => context.push('/bonds'),
                  child: Text(s('manage')),
                )
              : null,
        ),
        if (bonds.isNotEmpty)
          SizedBox(
            height: 118,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              children: [
                for (final b in bonds)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 14),
                    child: InkWell(
                      onTap: () =>
                          context.push('/users/${asJson(b['user'])['id']}'),
                      child: Column(
                        children: [
                          BondPair(
                            user,
                            UserCard.fromJson(asJson(b['user'])),
                            b['kind'] as String,
                          ),
                          Text(
                            '${s('bond.${b['kind']}')}، ${s('days', {'n': context.number(b['days'] as int)})}',
                            style: context.text.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class BondsScreen extends ConsumerWidget {
  const BondsScreen({super.key});

  Future<void> _ask(BuildContext context, WidgetRef ref) async {
    final s = context.s;
    final api = ref.read(apiProvider);
    final page = asJson(
      await api.get(
        '/social/users/${ref.read(myIdProvider)}/friends',
        query: {'limit': 50},
      ),
    );
    if (!context.mounted) return;
    final friends = mapList(page['items'], UserCard.fromJson);
    if (friends.isEmpty) return toast(context, s('noFriends'));
    final who = await choose<String>(context, [
      for (final f in friends) (value: f.id, label: f.displayName, icon: null),
    ], title: s('bondWith'));
    if (who == null || !context.mounted) return;
    final kind = await choose<String>(context, [
      for (final k in _bondIcons.keys)
        (value: k, label: '${_bondIcons[k]}  ${s('bond.$k')}', icon: null),
    ], title: s('bondKind'));
    if (kind == null || !context.mounted) return;
    await attempt(
      context,
      () => api.post('/together/bonds/$who', {'kind': kind}),
      done: s('bondAsked'),
    );
    ref.invalidate(bondsProvider(''));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final async = ref.watch(bondsProvider(''));
    final me = ref.watch(meProvider);
    Future<void> act(Future<dynamic> Function() f) async {
      await attempt(context, f);
      ref.invalidate(bondsProvider);
    }

    return Scaffold(
      appBar: AppBar(title: Text(s('bonds'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => attempt(context, () => _ask(context, ref)),
        icon: const Icon(Icons.favorite),
        label: Text(s('newBond')),
      ),
      body: async.when(
        loading: () => loader,
        error: (e, _) =>
            ErrorState(e, onRetry: () => ref.invalidate(bondsProvider(''))),
        data: (list) => list.isEmpty
            ? EmptyState(s('noBonds'))
            : ListView(
                padding: const EdgeInsets.only(bottom: 90),
                children: [
                  for (final b in list)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                      child: Precious(
                        child: Column(
                          children: [
                            BondPair(
                              UserCard.fromJson(me!.json),
                              UserCard.fromJson(asJson(b['user'])),
                              b['kind'] as String,
                              size: 64,
                            ),
                            Text(
                              '${s('bond.${b['kind']}')}: ${asJson(b['user'])['displayName']}',
                              style: context.text.titleMedium?.copyWith(
                                color: Precious.light,
                              ),
                            ),
                            Text(
                              b['state'] == 'active'
                                  ? s('days', {
                                      'n': context.number(b['days'] as int),
                                    })
                                  : b['mine'] == true
                                  ? s('waitingAnswer')
                                  : s('bondRequest'),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: [
                                if (b['state'] != 'active' && b['mine'] != true)
                                  BusyButton(
                                    compact: true,
                                    label: s('accept'),
                                    onPressed: () async {
                                      await api.post(
                                        '/together/bonds/${b['id']}/accept',
                                      );
                                      ref.invalidate(bondsProvider);
                                      if (context.mounted) {
                                        playFx(context, 'hearts', seconds: 4);
                                      }
                                    },
                                  ),
                                OutlinedButton(
                                  onPressed: () async {
                                    if (b['state'] != 'active' ||
                                        await confirm(
                                          context,
                                          s('endBond'),
                                          s('endBondBody'),
                                        )) {
                                      await act(
                                        () => api.delete(
                                          '/together/bonds/${b['id']}',
                                        ),
                                      );
                                    }
                                  },
                                  child: Text(
                                    s(
                                      b['state'] == 'active'
                                          ? 'endBond'
                                          : b['mine'] == true
                                          ? 'cancel'
                                          : 'decline',
                                    ),
                                  ),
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

// ---------- Meets ----------
/// Coming meets of one room, or of every room with an empty id.
final meetsProvider = FutureProvider.autoDispose.family<List<Json>, String>(
  (ref, room) async => mapList(
    await ref
        .read(apiProvider)
        .get(room.isEmpty ? '/together/meets' : '/together/rooms/$room/meets'),
    (j) => j,
  ),
);

class MeetTile extends ConsumerWidget {
  const MeetTile(this.meet, {super.key, this.showRoom = true});
  final Json meet;
  final bool showRoom;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final started = meet['started'] == true;
    final on = meet['mine'] == true;
    return ListTile(
      leading: Avatar(
        name: meet['roomName'] as String,
        url: meet['roomImage'] as String?,
        size: 42,
        lit: started,
      ),
      title: Text(meet['title'] as String),
      subtitle: Text(
        [
          if (showRoom) meet['roomName'],
          started ? s('meetNow') : meetTime(context, meet['at'] as String),
          s('waitingN', {'n': context.number(meet['count'] as int)}),
          if ('${meet['note']}'.isNotEmpty) '\n${meet['note']}',
        ].join('، ').replaceAll('، \n', '\n'),
      ),
      trailing: started
          ? FilledButton(
              onPressed: () => context.push('/rooms/${meet['roomId']}'),
              child: Text(s('enter')),
            )
          : IconButton(
              tooltip: s(on ? 'noReminder' : 'remindMe'),
              icon: Icon(
                on
                    ? Icons.notifications_active
                    : Icons.notification_add_outlined,
                color: on ? context.colors.warm : null,
              ),
              onPressed: () async {
                await attempt(
                  context,
                  () => api.put('/together/meets/${meet['id']}/remind', {
                    'on': !on,
                  }),
                  done: s(on ? 'reminderOff' : 'reminderOn'),
                );
                ref.invalidate(meetsProvider);
              },
            ),
      onTap: () => context.push('/rooms/${meet['roomId']}'),
      onLongPress: meet['mayDelete'] != true
          ? null
          : () async {
              if (await confirm(
                    context,
                    s('cancelMeet'),
                    meet['title'] as String,
                  ) &&
                  context.mounted) {
                await attempt(
                  context,
                  () => api.delete('/together/meets/${meet['id']}'),
                );
                ref.invalidate(meetsProvider);
              }
            },
    );
  }
}

class MeetsScreen extends ConsumerWidget {
  const MeetsScreen({super.key, this.roomId = '', this.mayAdd = false});
  final String roomId;
  final bool mayAdd;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final s = context.s;
    final title = await askText(
      context,
      s('meetTitle'),
      hint: s('meetHint'),
      maxLength: 80,
    );
    if (title == null || !context.mounted) return;
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 59)),
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 22, minute: 0),
    );
    if (time == null || !context.mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    await attempt(
      context,
      () => ref.read(apiProvider).post('/together/rooms/$roomId/meets', {
        'title': title,
        'at': at.toUtc().toIso8601String(),
      }),
      done: s('done'),
    );
    ref.invalidate(meetsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(context.s('meets'))),
    floatingActionButton: mayAdd
        ? FloatingActionButton.extended(
            onPressed: () => _add(context, ref),
            icon: const Icon(Icons.add_alarm),
            label: Text(context.s('newMeet')),
          )
        : null,
    body: ref
        .watch(meetsProvider(roomId))
        .when(
          loading: () => loader,
          error: (e, _) => ErrorState(
            e,
            onRetry: () => ref.invalidate(meetsProvider(roomId)),
          ),
          data: (list) => list.isEmpty
              ? EmptyState(context.s('noMeets'))
              : ListView(
                  padding: const EdgeInsets.only(bottom: 90),
                  children: [
                    Panel(
                      children: [
                        for (final m in list)
                          MeetTile(m, showRoom: roomId.isEmpty),
                      ],
                    ),
                  ],
                ),
        ),
  );
}

// ---------- Watching together ----------
final watchProvider = AsyncNotifierProvider.autoDispose
    .family<WatchController, Json?, String>(WatchController.new);

class WatchController extends AutoDisposeFamilyAsyncNotifier<Json?, String> {
  String get _path => '/together/rooms/$arg/watch';
  @override
  Future<Json?> build(String arg) async {
    listenLive(ref, (e) {
      if (e.name == 'watch:update' && e.data['roomId'] == arg) {
        final w = e.data['watch'];
        state = AsyncData(w == null ? null : asJson(w));
      }
    }, onReconnect: ref.invalidateSelf);
    final w = await ref.read(apiProvider).get(_path);
    return w == null ? null : asJson(w);
  }

  Future<void> set(Json body) async {
    final w = await ref.read(apiProvider).put(_path, body);
    state = AsyncData(w == null ? null : asJson(w));
  }

  Future<void> stop() => ref.read(apiProvider).delete(_path);
}

Future<void> startWatching(
  BuildContext context,
  WidgetRef ref,
  String roomId,
) async {
  final link = await askText(
    context,
    context.s('watchTogether'),
    hint: 'https://youtu.be/…',
  );
  if (link == null || !context.mounted) return;
  await attempt(
    context,
    () => ref.read(watchProvider(roomId).notifier).set({'link': link}),
  );
}

/// The video of the room, at the same second for everyone. Staff steer it; the others follow.
class WatchPanel extends ConsumerStatefulWidget {
  const WatchPanel(this.space, {super.key});
  final Space space;
  @override
  ConsumerState<WatchPanel> createState() => _WatchPanelState();
}

class _WatchPanelState extends ConsumerState<WatchPanel> {
  WebViewController? _web;
  String? _video;
  bool _hidden = false;

  void _open(Json w) {
    final video = w['video'] as String;
    if (_video == video) return _follow(w);
    _video = video;
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          // The player stays on its own page; nothing in it may lead elsewhere.
          onNavigationRequest: (r) =>
              !r.isMainFrame || r.url.startsWith('$apiUrl/watch/')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      )
      ..addJavaScriptChannel('Samar', onMessageReceived: _said)
      ..loadRequest(Uri.parse('$apiUrl${w['url']}'));
  }

  void _follow(Json w) {
    final passed = (DateTime.now().millisecondsSinceEpoch - _received) / 1000;
    final at = (w['position'] as num) + (w['playing'] == true ? passed : 0);
    _web?.runJavaScript('samar($at,${w['playing'] == true})');
  }

  int _received = 0;

  void _said(JavaScriptMessage m) {
    final d = asJson(jsonDecode(m.message));
    final w = ref.read(watchProvider(widget.space.id)).valueOrNull;
    if (w == null || !mounted) return;
    if (d['ready'] == true) return _follow(w);
    if (d['error'] != null) return toast(context, context.s('videoBlocked'));
    // Only a person of the staff moves the video for everyone: 1 plays, 2 is paused.
    final state = d['state'];
    if (!widget.space.can('audio') || (state != 1 && state != 2)) return;
    final at = (d['at'] as num).toDouble();
    final expected =
        (w['position'] as num) +
        (w['playing'] == true
            ? (DateTime.now().millisecondsSinceEpoch - _received) / 1000
            : 0);
    if ((w['playing'] == true) == (state == 1) && (at - expected).abs() < 4) {
      return;
    }
    ref.read(watchProvider(widget.space.id).notifier).set({
      'playing': state == 1,
      'position': at,
    }).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    ref.listen(watchProvider(widget.space.id), (_, next) {
      final w = next.valueOrNull;
      _received = DateTime.now().millisecondsSinceEpoch;
      if (w != null && _video == w['video']) _follow(w);
    });
    final w = ref.watch(watchProvider(widget.space.id)).valueOrNull;
    if (w == null) {
      _video = null;
      _web = null;
      return const SizedBox.shrink();
    }
    if (_video != w['video']) {
      if (_received == 0) _received = DateTime.now().millisecondsSinceEpoch;
      _open(w);
    }
    return Material(
      color: Colors.black,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 36,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Icon(
                  w['song'] != null ? Icons.music_note_rounded : Icons.live_tv,
                  size: 18,
                  color: Colors.white,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    w['song'] != null
                        ? '${w['title'] ?? ''} · ${s('song.by', {'name': asJson(w['song'])['byName'] as String? ?? ''})}'
                        : s('watchTogether'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelMedium?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
                if (w['song'] != null &&
                    (widget.space.can('audio') ||
                        w['by'] == ref.read(myIdProvider)))
                  IconButton(
                    tooltip: s('song.skip'),
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                    ),
                    onPressed: () => attempt(
                      context,
                      () => ref
                          .read(apiProvider)
                          .post('/music/rooms/${widget.space.id}/skip'),
                    ),
                  ),
                IconButton(
                  tooltip: s(_hidden ? 'showVideo' : 'hideVideo'),
                  icon: Icon(
                    _hidden ? Icons.expand_more : Icons.expand_less,
                    color: Colors.white,
                  ),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
                if (widget.space.can('audio'))
                  IconButton(
                    tooltip: s('stopWatching'),
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => attempt(
                      context,
                      ref.read(watchProvider(widget.space.id).notifier).stop,
                    ),
                  ),
              ],
            ),
          ),
          // Hidden, it keeps playing: only its picture goes away.
          SizedBox(
            height: _hidden
                ? 1
                : math.min(
                    MediaQuery.sizeOf(context).width * 9 / 16,
                    MediaQuery.sizeOf(context).height * .32,
                  ),
            child: WebViewWidget(controller: _web!),
          ),
        ],
      ),
    );
  }
}
