import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:permission_handler/permission_handler.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import 'lively_room.dart';
import '../shared/widgets.dart';

enum AudioLink { off, connecting, on, lost }

class AudioView {
  const AudioView({
    this.session,
    this.link = AudioLink.off,
    this.micOn = false,
    this.speaking = const {},
    this.joinedAt,
    this.poor = false,
    this.deaf = false,
  });

  /// I turned the room's voices off on my phone (the speaker button). The stage goes on for everyone else.
  final bool deaf;

  /// The server's picture: seats, hands, listeners. null when nothing is live.
  final Json? session;
  final AudioLink link;
  final bool micOn, poor;

  /// user id → level from 0 to 1
  final Map<String, double> speaking;
  final DateTime? joinedAt;

  List<Json> get seats => mapList(session?['seats'], (s) => s);
  Json? seatOf(String userId) => seats
      .where((s) => s['user'] != null && asJson(s['user'])['id'] == userId)
      .firstOrNull;
  bool handUp(String userId) =>
      mapList(session?['hands'], (h) => h).any((h) => h['id'] == userId);

  AudioView copyWith({
    Json? Function()? session,
    AudioLink? link,
    bool? micOn,
    bool? poor,
    Map<String, double>? speaking,
    DateTime? Function()? joinedAt,
    bool? deaf,
  }) => AudioView(
    deaf: deaf ?? this.deaf,
    session: session == null ? this.session : session(),
    link: link ?? this.link,
    micOn: micOn ?? this.micOn,
    poor: poor ?? this.poor,
    speaking: speaking ?? this.speaking,
    joinedAt: joinedAt == null ? this.joinedAt : joinedAt(),
  );
}

/// Live audio of one room. The server owns the seats; LiveKit carries the sound. The microphone opens
/// only after the person presses it, and LiveKit refuses it from anyone without a seat.
class AudioController
    extends AutoDisposeFamilyAsyncNotifier<AudioView, String> {
  Api get _api => ref.read(apiProvider);
  String get _path => '/rooms/$arg/audio';
  String get _me => ref.read(myIdProvider);
  lk.Room? _room;
  lk.EventsListener<lk.RoomEvent>? _events;
  final invites = StreamController<Json>.broadcast();

  @override
  Future<AudioView> build(String arg) async {
    listenLive(ref, _onEvent, onReconnect: _refresh);
    ref.onDispose(() {
      _close();
      invites.close();
    });
    final s = await _api.get(_path);
    return AudioView(session: s == null ? null : asJson(s));
  }

  void _set(AudioView Function(AudioView) change) {
    final v = state.valueOrNull;
    if (v != null) state = AsyncData(change(v));
  }

  Future<void> _refresh() async {
    try {
      final s = await _api.get(_path);
      _set((v) => v.copyWith(session: () => s == null ? null : asJson(s)));
    } on ApiException {
      // The next event or reconnection corrects it.
    }
  }

  void _onEvent(ServerEvent e) {
    final d = e.data;
    if (d['roomId'] != arg) return;
    switch (e.name) {
      case 'audio:state':
        _set((v) => v.copyWith(session: () => d));
        // Off the stage or muted by staff: the microphone closes here as well.
        final seat = state.valueOrNull?.seatOf(_me);
        if ((seat == null || seat['muted'] == true) &&
            state.valueOrNull?.micOn == true) {
          setMic(false).ignore();
        }
      case 'audio:ended':
        _close();
        _set((_) => const AudioView());
      case 'audio:invite':
        invites.add(d);
      case 'audio:removed':
        if (d['banned'] == true) {
          _close();
          _set((v) => v.copyWith(link: AudioLink.off, joinedAt: () => null));
        }
    }
  }

  Future<void> start({int speakerLimitSeconds = 0}) async => _connect(
    asJson(
      await _api.post('$_path/start', {
        'speakerLimitSeconds': speakerLimitSeconds,
      }),
    ),
  );
  Future<void> join() async => _connect(asJson(await _api.post('$_path/join')));

  Future<void> _connect(Json ticket) async {
    _set(
      (v) => v.copyWith(
        session: () => asJson(ticket['state']),
        link: AudioLink.connecting,
      ),
    );
    await _close();
    final room = lk.Room(
      roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true),
    );
    _room = room;
    _events = room.createListener()
      ..on<lk.ActiveSpeakersChangedEvent>(
        (e) => _set(
          (v) => v.copyWith(
            speaking: {for (final p in e.speakers) p.identity: p.audioLevel},
          ),
        ),
      )
      ..on<lk.TrackSubscribedEvent>((e) {
        // Someone new on the stage while my speaker is off: their voice stays off too.
        if (state.valueOrNull?.deaf == true &&
            e.participant.audioTrackPublications.contains(e.publication)) {
          e.publication.disable().ignore();
        }
      })
      ..on<lk.RoomReconnectingEvent>(
        (_) => _set((v) => v.copyWith(link: AudioLink.connecting)),
      )
      ..on<lk.RoomReconnectedEvent>(
        (_) => _set((v) => v.copyWith(link: AudioLink.on)),
      )
      ..on<lk.ParticipantConnectionQualityUpdatedEvent>((e) {
        if (e.participant.identity == _me) {
          _set(
            (v) => v.copyWith(
              poor:
                  e.connectionQuality == lk.ConnectionQuality.poor ||
                  e.connectionQuality == lk.ConnectionQuality.lost,
            ),
          );
        }
      })
      ..on<lk.RoomDisconnectedEvent>((_) {
        if (_room == room) {
          _set((v) => v.copyWith(link: AudioLink.lost, micOn: false));
        }
      });
    try {
      await room.connect(ticket['url'] as String, ticket['token'] as String);
      _set(
        (v) => v.copyWith(link: AudioLink.on, joinedAt: () => DateTime.now()),
      );
    } catch (e) {
      await _close();
      _set((v) => v.copyWith(link: AudioLink.lost));
      rethrow;
    }
  }

  Future<void> _close() async {
    final room = _room, events = _events;
    _room = null;
    _events = null;
    await events?.dispose();
    await room?.disconnect();
    await room?.dispose();
  }

  Future<void> setMic(bool on) async {
    if (on && !(await Permission.microphone.request()).isGranted) {
      throw ApiException(
        'MIC_DENIED',
        _api.lang == 'ar'
            ? 'اسمح للتطبيق باستخدام الميكروفون من إعدادات الهاتف.'
            : 'Allow the microphone in the phone settings.',
        status: 400,
      );
    }
    await _room?.localParticipant?.setMicrophoneEnabled(on);
    _set((v) => v.copyWith(micOn: on));
  }

  /// The speaker button: every voice of the room off (or on again) on this phone only.
  Future<void> setDeaf(bool deaf) async {
    _set((v) => v.copyWith(deaf: deaf));
    for (final p
        in _room?.remoteParticipants.values ?? const <lk.RemoteParticipant>[]) {
      for (final pub in p.audioTrackPublications) {
        try {
          deaf ? await pub.disable() : await pub.enable();
        } catch (_) {}
      }
    }
  }

  Future<void> leave() async {
    await _close();
    _set(
      (v) => v.copyWith(
        link: AudioLink.off,
        micOn: false,
        speaking: const {},
        joinedAt: () => null,
      ),
    );
    await _api.post('$_path/leave');
  }

  Future<void> act(String method, String tail, [Object? body]) =>
      _api.call(method, '$_path$tail', body: body);
}

final audioProvider = AsyncNotifierProvider.autoDispose
    .family<AudioController, AudioView, String>(AudioController.new);

String clock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  return '${h > 0 ? '$h:' : ''}${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// The strip above the messages: closed, live, or the full stage.
class AudioStage extends ConsumerStatefulWidget {
  const AudioStage(this.space, {super.key});
  final Space space;
  @override
  ConsumerState<AudioStage> createState() => _AudioStageState();
}

class _AudioStageState extends ConsumerState<AudioStage> {
  late final Timer _tick;
  StreamSubscription<Json>? _invites;
  AudioController get _audio =>
      ref.read(audioProvider(widget.space.id).notifier);

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _invites = _audio.invites.stream.listen(_invited);
  }

  @override
  void dispose() {
    _tick.cancel();
    _invites?.cancel();
    super.dispose();
  }

  Future<void> _invited(Json d) async {
    if (!mounted) return;
    final yes = await confirm(
      context,
      context.s('audioInvite'),
      context.s('audioInviteBody', {'name': '${d['byName']}'}),
      action: context.s('goOnStage'),
    );
    if (mounted) {
      await attempt(
        context,
        () => _audio.act('POST', '/invite-reply', {'accept': yes}),
      );
    }
  }

  Duration _since(Object? iso) => iso is String
      ? DateTime.now().difference(DateTime.parse(iso).toLocal())
      : Duration.zero;

  Future<void> _seat(AudioView v, Json seat) async {
    final s = context.s;
    final staff = widget.space.can('audio');
    final myId = ref.read(myIdProvider);
    final user = seat['user'] == null
        ? null
        : UserCard.fromJson(asJson(seat['user']));
    if (user == null) {
      if (!staff) {
        if (v.link == AudioLink.on &&
            seat['locked'] != true &&
            v.seatOf(myId) == null) {
          await attempt(
            context,
            () => _audio.act('PUT', '/hand', {'raised': !v.handUp(myId)}),
          );
        }
        return;
      }
      final locked = seat['locked'] == true;
      final pick = await choose<String>(context, [
        (
          value: 'lock',
          label: s(locked ? 'unlockSeat' : 'lockSeat'),
          icon: locked ? Icons.lock_open : Icons.lock_outline,
        ),
      ]);
      if (pick != null && mounted) {
        await attempt(
          context,
          () => _audio.act('PUT', '/seats/${seat['n']}/lock', {
            'locked': !locked,
          }),
        );
      }
      return;
    }
    final mine = user.id == myId;
    final muted = seat['muted'] == true;
    final pick = await choose<String>(context, [
      if (mine)
        (value: 'stand', label: s('leaveSeat'), icon: Icons.arrow_downward),
      if (!mine && staff) ...[
        (
          value: 'mute',
          label: s(muted ? 'allowMic' : 'muteMic'),
          icon: muted ? Icons.mic : Icons.mic_off,
        ),
        if (!muted)
          for (final m in const [5, 15, 60])
            (
              value: 'mute:$m',
              label: s('muteMicFor', {
                'time': s(m < 60 ? 'minutes' : 'hours', {
                  'n': context.number(m < 60 ? m : m ~/ 60),
                }),
              }),
              icon: Icons.timer_outlined,
            ),
        (
          value: 'chat',
          label: s('muteChat'),
          icon: Icons.speaker_notes_off_outlined,
        ),
        (value: 'remove', label: s('offStage'), icon: Icons.arrow_downward),
        (value: 'ban', label: s('banAudio'), icon: Icons.block),
      ],
    ], title: user.displayName);
    if (pick == null || !mounted) return;
    final p = '/speakers/${user.id}';
    if (pick == 'chat') {
      // Writing muted in the room for a while, with the room's own tool.
      final minutes = await choose<int>(context, [
        for (final m in const [5, 15, 60, 360, 1440])
          (
            value: m,
            label: s(m < 60 ? 'minutes' : 'hours', {
              'n': context.number(m < 60 ? m : m ~/ 60),
            }),
            icon: Icons.timer_outlined,
          ),
      ], title: s('muteChat'));
      if (minutes == null || !mounted) return;
      await attempt(
        context,
        () => ref.read(apiProvider).post(
          '${widget.space.path}/members/${user.id}/mute',
          {'minutes': minutes},
        ),
      );
      return;
    }
    await attempt(
      context,
      () => switch (pick) {
        'stand' => _audio.act('POST', '/stand'),
        'mute' => _audio.act('PUT', p, {'muted': !muted}),
        String x when x.startsWith('mute:') => _audio.act('PUT', p, {
          'muted': true,
          'minutes': int.parse(x.substring(5)),
        }),
        _ => _audio.act('POST', '$p/remove', {'ban': pick == 'ban'}),
      },
    );
  }

  Future<void> _hands(AudioView v) async {
    final hands = mapList(v.session!['hands'], UserCard.fromJson);
    final id = await choose<String>(context, [
      for (final h in hands)
        (value: h.id, label: h.displayName, icon: Icons.back_hand_outlined),
    ], title: context.s('raisedHands'));
    if (id == null || !mounted) return;
    final yes = await confirm(
      context,
      context.s('raisedHands'),
      context.s('acceptHand'),
      action: context.s('goOnStage'),
    );
    if (mounted) {
      await attempt(
        context,
        () => _audio.act('POST', '/hands/$id/${yes ? 'accept' : 'reject'}'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(audioProvider(widget.space.id)).valueOrNull;
    if (v == null) return const SizedBox.shrink();
    final lively = ref.watch(roomStyleProvider) == 'lively';
    if (lively) {
      // The same stage, in white on the room's sky.
      final t = Theme.of(context);
      return Theme(
        data: t.copyWith(
          textTheme: t.textTheme.apply(
            bodyColor: Colors.white,
            displayColor: Colors.white,
          ),
          iconTheme: const IconThemeData(color: Colors.white),
          listTileTheme: const ListTileThemeData(
            textColor: Colors.white,
            iconColor: Colors.white,
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
          ),
        ),
        child: Builder(builder: (context) => _stage(context, v, lively: true)),
      );
    }
    return _stage(context, v);
  }

  /// The first two seats big, face to face, with the microphone between them; the others below, like a live room.
  Widget _livelySeats(AudioView v, int limit) {
    final s = context.s;
    final myId = ref.read(myIdProvider);
    final seats = v.seats;
    String? timeOf(Json x) => x['user'] == null
        ? null
        : limit > 0
        ? clock(Duration(seconds: limit) - _since(x['since']))
        : clock(_since(x['since']));
    final reactions = ref.watch(reactionsProvider(widget.space.id));
    var best = 0;
    String? crowned;
    for (final x in seats) {
      final c = x['charm'] as int? ?? 0;
      if (x['user'] != null && c > best) {
        best = c;
        crowned = asJson(x['user'])['id'] as String;
      }
    }
    Widget seat(Json x, double size, List<Color> colors) {
      final user = x['user'] == null
          ? null
          : UserCard.fromJson(asJson(x['user']));
      return NeonSeat(
        charm: x['charm'] as int? ?? 0,
        crown: user != null && user.id == crowned,
        reaction: user == null ? null : reactions[user.id],
        user: user,
        size: size,
        level: user == null ? 0 : v.speaking[user.id] ?? 0,
        label:
            user?.displayName ??
            s('seat', {'n': context.number(x['n'] as int)}),
        locked: x['locked'] == true,
        muted: x['muted'] == true,
        time: timeOf(x),
        colors: colors,
        onTap: () => _seat(v, x),
      );
    }

    final mine = v.seatOf(myId);
    final top = seats.take(2).toList();
    final rest = seats.skip(2).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (top.isNotEmpty)
              seat(top[0], 74, const [Neon.cyan, Neon.violet, Neon.cyan]),
            const SizedBox(width: 8),
            MicOrb(
              icon: mine != null
                  ? (v.micOn ? Icons.mic : Icons.mic_off)
                  : (v.handUp(myId)
                        ? Icons.back_hand
                        : Icons.back_hand_outlined),
              tooltip: s(
                mine != null
                    ? (v.micOn ? 'muteMic' : 'openMic')
                    : (v.handUp(myId) ? 'lowerHand' : 'raiseHand'),
              ),
              onTap: mine != null
                  ? (mine['muted'] == true
                        ? null
                        : () => attempt(context, () => _audio.setMic(!v.micOn)))
                  : () => attempt(
                      context,
                      () => _audio.act('PUT', '/hand', {
                        'raised': !v.handUp(myId),
                      }),
                    ),
            ),
            const SizedBox(width: 8),
            if (top.length > 1)
              seat(top[1], 74, const [Neon.pink, Neon.gold, Neon.pink]),
          ],
        ),
        if (rest.isNotEmpty) const SizedBox(height: 6),
        Wrap(
          spacing: 2,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            for (final x in rest)
              seat(x, 44, const [Neon.gold, Neon.pink, Neon.violet, Neon.gold]),
          ],
        ),
      ],
    );
  }

  Widget _stage(BuildContext context, AudioView v, {bool lively = false}) {
    final s = context.s;
    final c = context.colors;
    final staff = widget.space.can('audio');
    if (v.session == null) {
      if (!staff) return const SizedBox.shrink();
      return ListTile(
        tileColor: lively ? Colors.black26 : c.panel,
        leading: Icon(
          Icons.mic_none,
          color: lively ? Colors.white : c.accentText,
        ),
        title: Text(s('audioStart')),
        trailing: BusyButton(
          compact: true,
          label: s('start'),
          onPressed: _audio.start,
        ),
      );
    }
    final time = clock(_since(v.session!['startedAt']));
    final listeners = v.session!['listeners'] as int;
    if (v.link == AudioLink.off || v.link == AudioLink.lost) {
      return ListTile(
        tileColor: lively ? Colors.black26 : c.panel,
        leading: Icon(Icons.graphic_eq, color: c.warm),
        title: Text(s(v.link == AudioLink.lost ? 'audioLost' : 'audioLive')),
        subtitle: Text(
          '$time، ${s('listeners', {'n': context.number(listeners)})}',
        ),
        trailing: BusyButton(
          compact: true,
          label: s('listen'),
          onPressed: widget.space.joined ? _audio.join : null,
        ),
      );
    }
    final myId = ref.watch(myIdProvider);
    final seat = v.seatOf(myId);
    final hands = (v.session!['hands'] as List).length;
    final limit = v.session!['speakerLimitSeconds'] as int;
    return Material(
      color: lively ? Colors.transparent : c.panel,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const SizedBox(width: 8),
                Icon(
                  v.poor
                      ? Icons.signal_cellular_connected_no_internet_0_bar
                      : Icons.graphic_eq,
                  color: v.poor
                      ? Theme.of(context).colorScheme.error
                      : c.accentText,
                  size: 18,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    v.link == AudioLink.connecting
                        ? s('connecting')
                        : '$time، ${s('listeners', {'n': context.number(listeners)})}',
                    style: context.text.labelMedium,
                  ),
                ),
                if (v.joinedAt != null)
                  Text(
                    s('youFor', {
                      'time': clock(DateTime.now().difference(v.joinedAt!)),
                    }),
                    style: context.text.bodySmall,
                  ),
                const SizedBox(width: 8),
              ],
            ),
            const SizedBox(height: 8),
            if (lively)
              _livelySeats(v, limit)
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final x in v.seats)
                    _Seat(
                      x,
                      level: x['user'] == null
                          ? 0
                          : v.speaking[asJson(x['user'])['id']] ?? 0,
                      time: x['user'] == null
                          ? null
                          : limit > 0
                          ? clock(Duration(seconds: limit) - _since(x['since']))
                          : clock(_since(x['since'])),
                      onTap: () => _seat(v, x),
                    ),
                ],
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (lively)
                  const SizedBox.shrink()
                else if (seat != null)
                  IconButton.filled(
                    tooltip: s(v.micOn ? 'muteMic' : 'openMic'),
                    onPressed: seat['muted'] == true
                        ? null
                        : () => attempt(context, () => _audio.setMic(!v.micOn)),
                    icon: Icon(v.micOn ? Icons.mic : Icons.mic_off),
                  )
                else
                  TextButton.icon(
                    onPressed: () => attempt(
                      context,
                      () => _audio.act('PUT', '/hand', {
                        'raised': !v.handUp(myId),
                      }),
                    ),
                    icon: Icon(
                      v.handUp(myId)
                          ? Icons.back_hand
                          : Icons.back_hand_outlined,
                    ),
                    label: Text(s(v.handUp(myId) ? 'lowerHand' : 'raiseHand')),
                  ),
                if (staff && hands > 0)
                  TextButton(
                    onPressed: () => _hands(v),
                    child: Text(
                      '${s('raisedHands')} (${context.number(hands)})',
                    ),
                  ),
                TextButton(
                  onPressed: () => attempt(context, _audio.leave),
                  child: Text(s('leaveAudio')),
                ),
                if (staff)
                  IconButton(
                    tooltip: s('endAudio'),
                    icon: const Icon(Icons.stop_circle_outlined),
                    onPressed: () async {
                      if (await confirm(
                            context,
                            s('endAudio'),
                            s('endAudioBody'),
                          ) &&
                          context.mounted) {
                        await attempt(
                          context,
                          () => _audio.act('POST', '/end'),
                        );
                      }
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Seat extends StatelessWidget {
  const _Seat(this.seat, {required this.level, this.time, required this.onTap});
  final Json seat;
  final double level;
  final String? time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final user = seat['user'] == null
        ? null
        : UserCard.fromJson(asJson(seat['user']));
    final locked = seat['locked'] == true;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 68,
        child: Column(
          children: [
            AnimatedContainer(
              duration: context.still
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: level > 0
                    ? [
                        BoxShadow(
                          color: c.accent.withAlpha(160),
                          blurRadius: 8 + level * 24,
                        ),
                      ]
                    : const [],
              ),
              child: user != null
                  ? Avatar.of(user, size: 46)
                  : CircleAvatar(
                      radius: 23,
                      backgroundColor: c.raised,
                      child: Icon(
                        locked ? Icons.lock_outline : Icons.add,
                        color: c.dim,
                      ),
                    ),
            ),
            const SizedBox(height: 4),
            Text(
              user?.displayName ??
                  context.s('seat', {'n': context.number(seat['n'] as int)}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelSmall,
            ),
            if (user != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (seat['muted'] == true)
                    Icon(Icons.mic_off, size: 12, color: c.dim),
                  Text(
                    time ?? '',
                    textDirection: TextDirection.ltr,
                    style: context.text.labelSmall?.copyWith(color: c.dim),
                  ),
                  if ((seat['charm'] as int? ?? 0) > 0)
                    Text(
                      ' ❤${compactNumber(seat['charm'] as int)}',
                      textDirection: TextDirection.ltr,
                      style: context.text.labelSmall?.copyWith(color: c.warm),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
