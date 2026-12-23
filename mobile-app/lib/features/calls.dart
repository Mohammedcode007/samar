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
import '../core/strings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';

/// Starts a voice or video call from a private chat and opens its screen. The server decides whether this person
/// may be called (their privacy rules and the team's settings), and says so in words when not.
Future<void> startCall(
  BuildContext context,
  WidgetRef ref,
  String userId, {
  bool video = false,
}) async {
  if (!(await Permission.microphone.request()).isGranted) {
    if (context.mounted) toast(context, context.s('micNeeded'));
    return;
  }
  if (video && !(await Permission.camera.request()).isGranted) {
    if (context.mounted) toast(context, context.s('cameraNeeded'));
    return;
  }
  if (!context.mounted) return;
  await attempt(context, () async {
    final ticket = asJson(
      await ref.read(apiProvider).post('/calls', {
        'userId': userId,
        'video': video,
      }),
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

  // ---- The picture ----
  /// The camera may be turned on in this call (the team and the other person allow it).
  bool _canCamera = false;
  bool _camera = false, _front = true;

  /// The most lines the camera sends: the team's choice.
  int _quality = 540;

  /// Where my own small picture stands, moved with a finger.
  Offset _me = const Offset(16, 90);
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
      _connect(t, camera: _call?['video'] == true);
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

  lk.VideoParameters get _preset => switch (_quality) {
    360 => lk.VideoParametersPresets.h360_169,
    720 => lk.VideoParametersPresets.h720_169,
    _ => lk.VideoParametersPresets.h540_169,
  };

  lk.CameraCaptureOptions get _capture => lk.CameraCaptureOptions(
    cameraPosition: _front ? lk.CameraPosition.front : lk.CameraPosition.back,
    params: _preset,
  );

  Future<void> _connect(Json ticket, {bool camera = false}) async {
    final media = asJson(ticket['media'] ?? const {});
    _canCamera = media['camera'] == true;
    _quality = media['quality'] as int? ?? 540;
    // The picture gets smaller by itself when the network is weak, instead of the call breaking up.
    final room = lk.Room(
      roomOptions: lk.RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: _capture,
      ),
    );
    _room = room;
    void again(_) {
      if (mounted) setState(() {});
    }

    room.createListener()
      ..on<lk.ParticipantConnectedEvent>((_) {
        if (mounted) setState(() => _peerIn = true);
      })
      ..on<lk.ParticipantDisconnectedEvent>((_) {
        if (mounted) setState(() => _peerIn = false);
      })
      ..on<lk.TrackSubscribedEvent>(again)
      ..on<lk.TrackUnsubscribedEvent>(again)
      ..on<lk.TrackMutedEvent>(again)
      ..on<lk.TrackUnmutedEvent>(again)
      ..on<lk.LocalTrackPublishedEvent>(again)
      ..on<lk.LocalTrackUnpublishedEvent>(again);
    try {
      await room.connect(ticket['url'] as String, ticket['token'] as String);
      if (_room != room) {
        await room.disconnect();
        return;
      }
      await room.localParticipant?.setMicrophoneEnabled(_mic);
      // A video call is heard on the loudspeaker, as the phone is held away.
      if (camera && _canCamera) {
        _speaker = true;
        await _setCamera(true);
      }
      await lk.Hardware.instance.setSpeakerphoneOn(_speaker);
      if (mounted) setState(() => _peerIn = room.remoteParticipants.isNotEmpty);
    } catch (_) {
      if (mounted) toast(context, context.s('callNoVoice'));
    }
  }

  Future<void> _setCamera(bool on) async {
    if (on && !(await Permission.camera.request()).isGranted) {
      if (mounted) toast(context, context.s('cameraNeeded'));
      return;
    }
    try {
      await _room?.localParticipant?.setCameraEnabled(
        on,
        cameraCaptureOptions: _capture,
      );
      if (mounted) setState(() => _camera = on);
    } catch (_) {
      if (mounted) toast(context, context.s('cameraFailed'));
    }
  }

  Future<void> _flip() async {
    final track = _myTrack;
    if (track == null) return;
    final front = !_front;
    try {
      await track.setCameraPosition(
        front ? lk.CameraPosition.front : lk.CameraPosition.back,
      );
      if (mounted) setState(() => _front = front);
    } catch (_) {
      if (mounted) toast(context, context.s('cameraFailed'));
    }
  }

  /// My own camera, while it is on.
  lk.LocalVideoTrack? get _myTrack {
    final publications = _room?.localParticipant?.videoTrackPublications;
    if (publications == null) return null;
    for (final p in publications) {
      final t = p.track;
      if (t is lk.LocalVideoTrack && !p.muted) return t;
    }
    return null;
  }

  /// The other person's camera, while it is on.
  lk.VideoTrack? get _peerTrack {
    final people = _room?.remoteParticipants.values;
    if (people == null) return null;
    for (final person in people) {
      for (final p in person.videoTrackPublications) {
        final t = p.track;
        if (p.subscribed && !p.muted && t is lk.VideoTrack) return t;
      }
    }
    return null;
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

  Future<void> _answer({bool video = false}) async {
    if (_busy) return;
    if (!(await Permission.microphone.request()).isGranted) {
      if (mounted) toast(context, context.s('micNeeded'));
      return;
    }
    if (video && !(await Permission.camera.request()).isGranted) {
      if (mounted) toast(context, context.s('cameraNeeded'));
      video = false;
    }
    setState(() => _busy = true);
    try {
      final ticket = asJson(await _api.post('/calls/${widget.id}/accept'));
      _update(asJson(ticket['call']));
      await _connect(ticket, camera: video);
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

  Widget _answers(S s) {
    final video = _call?['video'] == true;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _Round(
          icon: Icons.call_end,
          color: const Color(0xFFE5484D),
          label: s('callDecline'),
          onTap: _decline,
        ),
        // A video call may be answered with the voice only.
        _Round(
          icon: Icons.call,
          color: const Color(0xFF2FA36B),
          label: s(video ? 'callAnswerVoice' : 'callAnswer'),
          onTap: () => _answer(),
          shake: !video && !context.still,
          pulse: _pulse,
        ),
        if (video)
          _Round(
            icon: Icons.videocam,
            color: const Color(0xFF2FA36B),
            label: s('callAnswerVideo'),
            onTap: () => _answer(video: true),
            shake: !context.still,
            pulse: _pulse,
          ),
      ],
    );
  }

  Widget _controls(S s) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 10,
    runSpacing: 14,
    children: [
      _Round(
        icon: _mic ? Icons.mic : Icons.mic_off,
        color: _mic ? Colors.white24 : Colors.white,
        ink: _mic ? Colors.white : Colors.black,
        label: s(_mic ? 'callMute' : 'callUnmute'),
        onTap: () async {
          setState(() => _mic = !_mic);
          await _room?.localParticipant?.setMicrophoneEnabled(_mic);
        },
      ),
      if (_canCamera)
        _Round(
          icon: _camera ? Icons.videocam : Icons.videocam_off,
          color: _camera ? Colors.white : Colors.white24,
          ink: _camera ? Colors.black : Colors.white,
          label: s(_camera ? 'callCameraOff' : 'callCameraOn'),
          onTap: () => _setCamera(!_camera),
        ),
      if (_camera)
        _Round(
          icon: Icons.cameraswitch,
          color: Colors.white24,
          label: s('callFlip'),
          onTap: _flip,
        ),
      _Round(
        icon: Icons.volume_up,
        color: _speaker ? Colors.white : Colors.white24,
        ink: _speaker ? Colors.black : Colors.white,
        label: s('callSpeaker'),
        onTap: () async {
          setState(() => _speaker = !_speaker);
          await lk.Hardware.instance.setSpeakerphoneOn(_speaker);
        },
      ),
      _Round(
        icon: Icons.call_end,
        color: const Color(0xFFE5484D),
        label: s('callHangUp'),
        onTap: _hangUp,
      ),
    ],
  );

  /// The other person fills the screen; my own picture is small, in a corner I can move it to.
  Widget _videoView(
    S s,
    UserCard? peer,
    String status,
    lk.VideoTrack? peerTrack,
    lk.LocalVideoTrack? myTrack,
  ) {
    final size = MediaQuery.sizeOf(context);
    const w = 110.0, h = 160.0;
    return Scaffold(
      backgroundColor: Colors.black,
      // The screen is the stack's size; without this it shrank to the name at the top.
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: peerTrack != null
                ? lk.VideoTrackRenderer(peerTrack, fit: lk.VideoViewFit.cover)
                : Center(
                    child: peer == null
                        ? const SizedBox.shrink()
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Avatar.of(peer, size: 110),
                              const SizedBox(height: 12),
                              Text(
                                s('callPeerNoCamera'),
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                  ),
          ),
          // Shade at the top and the bottom, so the words and buttons read on any picture.
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x99000000),
                      Color(0x00000000),
                      Color(0x00000000),
                      Color(0xB3000000),
                    ],
                    stops: [0, .2, .65, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            peer?.displayName ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleLarge?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            status,
                            style: const TextStyle(
                              color: Color(0xFFD8B4FE),
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (myTrack != null)
            Positioned(
              left: _me.dx.clamp(8, size.width - w - 8),
              top: _me.dy.clamp(
                MediaQuery.paddingOf(context).top + 70,
                size.height - h - 200,
              ),
              child: GestureDetector(
                onPanUpdate: (d) => setState(() => _me += d.delta),
                onDoubleTap: _flip,
                child: Container(
                  width: w,
                  height: h,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white54, width: 1.5),
                    boxShadow: const [
                      BoxShadow(color: Colors.black54, blurRadius: 14),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: lk.VideoTrackRenderer(
                    myTrack,
                    fit: lk.VideoViewFit.cover,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 26),
                child: _controls(s),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final call = _call;
    final peer = call == null ? null : UserCard.fromJson(asJson(call['peer']));
    final status = switch (_status) {
      'ringing' =>
        _outgoing
            ? s('callRinging')
            : s(call?['video'] == true ? 'callIncomingVideo' : 'callIncoming'),
      'active' => _peerIn || _room == null ? _clock() : s('callConnecting'),
      'declined' => s('callDeclined'),
      'missed' => s('callMissed'),
      _ => s('callEnded'),
    };
    final ringingHere = _status == 'ringing' && !_outgoing;
    final peerTrack = _peerTrack, myTrack = _myTrack;
    if (_status == 'active' && (peerTrack != null || myTrack != null)) {
      return PopScope(
        canPop: _over,
        child: _videoView(s, peer, status, peerTrack, myTrack),
      );
    }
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
                if (ringingHere) _answers(s) else if (!_over) _controls(s),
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
          dimension: 64,
          child: Icon(icon, color: ink, size: 28),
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
