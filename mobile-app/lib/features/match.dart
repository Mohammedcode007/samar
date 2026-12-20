import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:permission_handler/permission_handler.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'audio_stage.dart' show clock;
import 'report_sheet.dart';

/// A short voice call with someone new. Both are adults, and either can leave at any second.
class MatchScreen extends ConsumerStatefulWidget {
  const MatchScreen({super.key});
  @override
  ConsumerState<MatchScreen> createState() => _MatchScreenState();
}

class _MatchScreenState extends ConsumerState<MatchScreen> {
  late final Api _api = ref.read(apiProvider);
  StreamSubscription<ServerEvent>? _sub;
  Timer? _again, _tick;
  lk.Room? _room;
  Json? _live;
  int _skew = 0;
  bool _adult = false, _waiting = false, _mic = true, _friends = false;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(socketProvider).events.listen((e) {
      if (!mounted) return;
      switch (e.name) {
        case 'match:found':
          attempt(context, () => _begin(e.data));
        case 'match:end' when e.data['id'] == _live?['id']:
          final friends = _friends;
          _hang();
          if (!friends) {
            toast(
              context,
              context.s(e.data['why'] == 'time' ? 'matchTime' : 'matchLeft'),
            );
          }
        case 'match:friends':
          setState(() => _friends = true);
          playFx(context, 'hearts', seconds: 4);
          toast(context, context.s('nowFriends'));
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _live != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    _again?.cancel();
    if (_waiting || _live != null) _api.post('/match/leave').ignore();
    _room?.disconnect();
    _room?.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    if (!(await Permission.microphone.request()).isGranted) {
      if (mounted) toast(context, context.s('micNeeded'));
      return;
    }
    final r = asJson(await _api.post('/match/join', {'adult': true}));
    if (!mounted) return;
    if (r['live'] != null) return _begin(asJson(r['live']));
    setState(() => _waiting = true);
    // The place in the line is kept for two minutes, so it is renewed while this page is open.
    _again?.cancel();
    _again = Timer(const Duration(seconds: 55), () {
      if (mounted && _waiting) attempt(context, _look);
    });
  }

  Future<void> _begin(Json live) async {
    _again?.cancel();
    setState(() {
      _waiting = false;
      _friends = false;
      _mic = true;
      _live = live;
      _skew = (live['now'] as int) - DateTime.now().millisecondsSinceEpoch;
    });
    final room = lk.Room();
    _room = room;
    await room.connect(live['url'] as String, live['token'] as String);
    if (_room != room) {
      await room.disconnect();
      return;
    }
    await room.localParticipant?.setMicrophoneEnabled(true);
  }

  void _hang() {
    _again?.cancel();
    final room = _room;
    _room = null;
    room?.disconnect().then((_) => room.dispose());
    if (mounted) {
      setState(() {
        _live = null;
        _waiting = false;
      });
    }
  }

  Future<void> _leave() async {
    _hang();
    await _api.post('/match/leave');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final live = _live;
    final user = live == null ? null : UserCard.fromJson(asJson(live['user']));
    final left = live == null
        ? 0
        : (live['endsAt'] as int) -
              _skew -
              DateTime.now().millisecondsSinceEpoch;
    return Scaffold(
      appBar: AppBar(
        title: Text(s('voiceMatch')),
        actions: [
          if (user != null)
            IconButton(
              tooltip: s('report'),
              icon: const Icon(Icons.flag_outlined),
              onPressed: () =>
                  showReport(context, targetType: 'user', targetId: user.id),
            ),
        ],
      ),
      body: Ambient(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 210,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (_waiting || live != null)
                        FxPaint((c, box, t) {
                          final m = box.width / 2;
                          for (var i = 0; i < 4; i++) {
                            final p = (t * .45 + i / 4) % 1;
                            c.ring(
                              m,
                              m,
                              46 + p * (m - 50),
                              2.5,
                              const [
                                0xE9B949, 0xE5588F, 0x5FB8F0, 0xE9B949, //
                              ],
                              t + i,
                              1 - p,
                            );
                          }
                        }, size: const Size.square(210)),
                      user == null
                          ? const Text('🎙️', style: TextStyle(fontSize: 64))
                          : Avatar.of(user, size: 100),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (user != null) ...[
                  Text(user.displayName, style: context.text.headlineMedium),
                  Text(
                    clock(Duration(milliseconds: math.max(0, left))),
                    style: context.text.displayLarge,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton.filledTonal(
                        tooltip: s(_mic ? 'muteMic' : 'allowMic'),
                        icon: Icon(_mic ? Icons.mic : Icons.mic_off),
                        onPressed: () async {
                          setState(() => _mic = !_mic);
                          await _room?.localParticipant?.setMicrophoneEnabled(
                            _mic,
                          );
                        },
                      ),
                      const SizedBox(width: 14),
                      FilledButton.icon(
                        icon: const Icon(Icons.favorite),
                        label: Text(s(_friends ? 'nowFriends' : 'stayFriends')),
                        onPressed: _friends || live!['liked'] == true
                            ? null
                            : () => attempt(context, () async {
                                await _api.post('/match/${live['id']}/like');
                                if (mounted) {
                                  setState(
                                    () => _live = {...live, 'liked': true},
                                  );
                                }
                              }),
                      ),
                      const SizedBox(width: 14),
                      IconButton.filled(
                        tooltip: s('endCall'),
                        icon: const Icon(Icons.call_end),
                        onPressed: () => attempt(context, _leave),
                      ),
                    ],
                  ),
                ] else if (_waiting) ...[
                  Text(s('lookingForSomeone'), style: context.text.titleLarge),
                  const SizedBox(height: 14),
                  OutlinedButton(
                    onPressed: () => attempt(context, _leave),
                    child: Text(s('cancel')),
                  ),
                ] else ...[
                  Text(
                    s('matchIntro'),
                    textAlign: TextAlign.center,
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: _adult,
                    title: Text(s('iAmAdult')),
                    onChanged: (v) => setState(() => _adult = v ?? false),
                  ),
                  const SizedBox(height: 8),
                  BusyButton(
                    label: s('startMatch'),
                    onPressed: _adult ? _look : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
