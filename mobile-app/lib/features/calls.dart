import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:permission_handler/permission_handler.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';

/// Starts a voice call from a private chat and opens its screen. The server decides whether this person may be
/// called (their privacy rule), and says so in words when not.
Future<void> startCall(
  BuildContext context,
  WidgetRef ref,
  String userId,
) async {
  if (!(await Permission.microphone.request()).isGranted) {
    if (context.mounted) toast(context, context.s('micNeeded'));
    return;
  }
  if (!context.mounted) return;
  await attempt(context, () async {
    final ticket = asJson(
      await ref.read(apiProvider).post('/calls', {'userId': userId}),
    );
    if (!context.mounted) return;
    final call = asJson(ticket['call']);
    await context.push('/calls/${call['id']}', extra: ticket);
  });
}

/// One call, from ringing to its end. The voice goes through LiveKit; the server only rings and hangs up.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen(this.id, {super.key, this.ticket});
  final String id;

  /// What /calls gave to the caller: the call and the way in. Null for the one who is rung.
  final Json? ticket;
  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen>
    with SingleTickerProviderStateMixin {
  Json? _call;
  lk.Room? _room;
  StreamSubscription<ServerEvent>? _live;
  Timer? _tick, _ring;
  bool _mic = true, _speaker = false, _busy = false, _peerIn = false;
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  Api get _api => ref.read(apiProvider);
  String get _status => _call?['status'] as String? ?? 'ringing';
  bool get _outgoing => _call?['outgoing'] as bool? ?? widget.ticket != null;
  bool get _over => !['ringing', 'active'].contains(_status);

  @override
  void initState() {
    super.initState();
    _live = ref.read(socketProvider).events.listen((e) {
      if (e.name == 'call:update' && e.data['id'] == widget.id) _update(e.data);
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    final t = widget.ticket;
    if (t != null) {
      _call = asJson(t['call']);
      _connect(t);
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      _update(asJson(await _api.get('/calls/${widget.id}')));
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  void _update(Json call) {
    final was = _status;
    setState(() => _call = call);
    // The person who is rung feels it, until they answer or it stops.
    if (!_outgoing && _status == 'ringing') {
      _ring ??= Timer.periodic(const Duration(milliseconds: 1300), (_) {
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
      });
    } else {
      _ring?.cancel();
      _ring = null;
    }
    if (was != _status && _over) {
      _hangUp(quiet: true);
      Future.delayed(const Duration(milliseconds: 1600), () {
        if (mounted && context.canPop()) context.pop();
      });
    }
  }

  Future<void> _connect(Json ticket) async {
    final room = lk.Room();
    _room = room;
    room.createListener()
      ..on<lk.ParticipantConnectedEvent>((_) {
        if (mounted) setState(() => _peerIn = true);
      })
      ..on<lk.ParticipantDisconnectedEvent>((_) {
        if (mounted) setState(() => _peerIn = false);
      });
    try {
      await room.connect(ticket['url'] as String, ticket['token'] as String);
      if (_room != room) {
        await room.disconnect();
        return;
      }
      await room.localParticipant?.setMicrophoneEnabled(_mic);
      await lk.Hardware.instance.setSpeakerphoneOn(_speaker);
      if (mounted) setState(() => _peerIn = room.remoteParticipants.isNotEmpty);
    } catch (_) {
      if (mounted) toast(context, context.s('callNoVoice'));
    }
  }

  Future<void> _hangUp({bool quiet = false}) async {
    final room = _room;
    _room = null;
    _ring?.cancel();
    _ring = null;
    await room?.disconnect();
    await room?.dispose();
    if (!quiet && !_over) {
      try {
        _update(asJson(await _api.post('/calls/${widget.id}/end')));
      } on ApiException {
        if (mounted && context.canPop()) context.pop();
      }
    }
  }

  Future<void> _answer() async {
    if (_busy) return;
    if (!(await Permission.microphone.request()).isGranted) {
      if (mounted) toast(context, context.s('micNeeded'));
      return;
    }
    setState(() => _busy = true);
    try {
      final ticket = asJson(await _api.post('/calls/${widget.id}/accept'));
      _update(asJson(ticket['call']));
      await _connect(ticket);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decline() async {
    try {
      _update(asJson(await _api.post('/calls/${widget.id}/decline')));
    } on ApiException {
      if (mounted && context.canPop()) context.pop();
    }
  }

  @override
  void dispose() {
    _live?.cancel();
    _tick?.cancel();
    _pulse.dispose();
    _hangUp();
    super.dispose();
  }

  String _clock() {
    final at = DateTime.tryParse('${_call?['answeredAt'] ?? ''}');
    if (at == null) return '';
    final s = DateTime.now().difference(at).inSeconds.clamp(0, 359999);
    String two(int v) => v.toString().padLeft(2, '0');
    return s >= 3600
        ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}'
        : '${two(s ~/ 60)}:${two(s % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final call = _call;
    final peer = call == null ? null : UserCard.fromJson(asJson(call['peer']));
    final status = switch (_status) {
      'ringing' => _outgoing ? s('callRinging') : s('callIncoming'),
      'active' => _peerIn || _room == null ? _clock() : s('callConnecting'),
      'declined' => s('callDeclined'),
      'missed' => s('callMissed'),
      _ => s('callEnded'),
    };
    final ringingHere = _status == 'ringing' && !_outgoing;
    return PopScope(
      canPop: _over,
      child: Scaffold(
        backgroundColor: const Color(0xFF120B24),
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF2A1458), Color(0xFF120B24), Color(0xFF0B0716)],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                const Spacer(),
                // The portrait breathes while it rings, and stays still once the voice is through.
                SizedBox.square(
                  dimension: 220,
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, child) => Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_status == 'ringing' && !context.still)
                          for (var k = 0; k < 3; k++)
                            Builder(
                              builder: (_) {
                                final p = (_pulse.value + k / 3) % 1;
                                return Container(
                                  width: 120 + 100 * p,
                                  height: 120 + 100 * p,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Color.fromRGBO(
                                        192,
                                        132,
                                        252,
                                        (1 - p) * .6,
                                      ),
                                      width: 2,
                                    ),
                                  ),
                                );
                              },
                            ),
                        child!,
                      ],
                    ),
                    child: peer == null
                        ? const SizedBox.shrink()
                        : Avatar.of(peer, size: 120),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  peer?.displayName ?? '',
                  style: context.text.headlineMedium?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  status,
                  style: context.text.titleMedium?.copyWith(
                    color: const Color(0xFFD8B4FE),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(flex: 2),
                if (ringingHere)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _Round(
                        icon: Icons.call_end,
                        color: const Color(0xFFE5484D),
                        label: s('callDecline'),
                        onTap: _decline,
                      ),
                      _Round(
                        icon: Icons.call,
                        color: const Color(0xFF2FA36B),
                        label: s('callAnswer'),
                        onTap: _answer,
                        shake: !context.still,
                        pulse: _pulse,
                      ),
                    ],
                  )
                else if (!_over)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _Round(
                        icon: _mic ? Icons.mic : Icons.mic_off,
                        color: _mic ? Colors.white24 : Colors.white,
                        ink: _mic ? Colors.white : Colors.black,
                        label: s(_mic ? 'callMute' : 'callUnmute'),
                        onTap: () async {
                          setState(() => _mic = !_mic);
                          await _room?.localParticipant?.setMicrophoneEnabled(
                            _mic,
                          );
                        },
                      ),
                      _Round(
                        icon: Icons.call_end,
                        color: const Color(0xFFE5484D),
                        label: s('callHangUp'),
                        onTap: _hangUp,
                      ),
                      _Round(
                        icon: Icons.volume_up,
                        color: _speaker ? Colors.white : Colors.white24,
                        ink: _speaker ? Colors.black : Colors.white,
                        label: s('callSpeaker'),
                        onTap: () async {
                          setState(() => _speaker = !_speaker);
                          await lk.Hardware.instance.setSpeakerphoneOn(
                            _speaker,
                          );
                        },
                      ),
                    ],
                  ),
                const SizedBox(height: 46),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
    this.ink = Colors.white,
    this.shake = false,
    this.pulse,
  });
  final IconData icon;
  final Color color, ink;
  final String label;
  final VoidCallback onTap;
  final bool shake;
  final Animation<double>? pulse;
  @override
  Widget build(BuildContext context) {
    Widget button = Material(
      color: color,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox.square(
          dimension: 72,
          child: Icon(icon, color: ink, size: 32),
        ),
      ),
    );
    final p = pulse;
    if (shake && p != null) {
      button = AnimatedBuilder(
        animation: p,
        builder: (_, child) => Transform.rotate(
          angle: math.sin(p.value * math.pi * 8) * .12,
          child: child,
        ),
        child: button,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        button,
        const SizedBox(height: 8),
        Text(
          label,
          style: context.text.labelMedium?.copyWith(color: Colors.white70),
        ),
      ],
    );
  }
}
