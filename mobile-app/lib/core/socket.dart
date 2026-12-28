import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api.dart';
import 'message_log.dart';
import 'models.dart';

typedef ServerEvent = ({String name, Json data});

/// One live connection for the whole app. It reconnects with a fresh token each time, because the
/// library would otherwise keep retrying with the token it started with.
class SocketService {
  SocketService(this._api) {
    _tokenSub = _api.tokens.listen((t) {
      if (connected.value) ask('auth:refresh', {'accessToken': t}).ignore();
    });
    _api.live = _call;
  }

  /// One API call over the open connection; null when it must go over HTTP.
  Future<dynamic>? _call(
    String method,
    String path,
    Json? query,
    Object? body,
  ) {
    // Signing out ends this very connection, so its answer must come another way.
    final ends =
        path.startsWith('/auth/') ||
        (method == 'DELETE' && path == '/users/me');
    if (!connected.value || ends) return null;
    return ask('api', {
      'method': method.toLowerCase(),
      'path': path,
      'lang': _api.lang,
      if (query != null)
        'query': {
          for (final e in query.entries)
            if (e.value != null) e.key: '${e.value}',
        },
      if (body != null) 'body': body,
    });
  }

  static const _events = [
    'message:new',
    'message:update',
    'message:hidden',
    'message:receipt',
    'conversation:update',
    'conversation:erased',
    'account:update',
    'typing:update',
    'presence:update',
    'friend:update',
    'radio:update',
    'notification:new',
    'poll:update',
    'room:message:new',
    'room:message:update',
    'room:update',
    'room:removed',
    'room:purged',
    'room:member',
    'room:entrance',
    'room:here',
    'room:presence',
    'room:boosted',
    'call:incoming',
    'call:update',
    'boost:update',
    'gift:effect',
    'gift:news',
    'group:message:new',
    'group:message:update',
    'group:update',
    'group:removed',
    'group:purged',
    'group:member',
    'space:typing',
    'audio:state',
    'audio:ended',
    'audio:invite',
    'audio:hand',
    'audio:removed',
    'wallet:update',
    'story:new',
    'support:message',
    'support:typing',
    'support:inbox',
    'game:update',
    'game:mine',
    'battle:update',
    'battle:score',
    'watch:update',
    'level:up',
    'growth:open',
    'streak:update',
    'bond:update',
    'match:found',
    'match:end',
    'match:friends',
  ];

  final Api _api;
  late final StreamSubscription<String> _tokenSub;
  final connected = ValueNotifier(false);
  final _controller = StreamController<ServerEvent>.broadcast();
  Stream<ServerEvent> get events => _controller.stream;

  /// Questions without an answer yet. A lost connection answers them all at once, instead of a long wait.
  final _asking = <Completer<dynamic>>{};
  io.Socket? _socket;
  Timer? _retry, _fresh;
  int _attempt = 0;
  bool _wanted = false;
  final _watching = <String, Set<String>>{};

  /// Public rooms I am inside. Closing a room's screen keeps me there; only "exit" takes me out.
  /// After a new connection the server is told again, so I stay counted.
  final insideRooms = <String>{};
  Set<String> _asked = {};

  /// Signed in and meant to be connected (the reconnect bar shows only then).
  bool get wanted => _wanted;

  void start() {
    if (_wanted) return;
    _wanted = true;
    _open();
  }

  void stop() {
    _wanted = false;
    _retry?.cancel();
    _close();
  }

  /// Call when the app returns to the screen: skips the rest of the waiting time.
  void nudge() {
    if (!_wanted || connected.value) return;
    _attempt = 0;
    _retry?.cancel();
    _open();
  }

  /// Every 15 seconds a tiny question to the server. A phone that loses its internet does not always
  /// close the socket, so questions left unanswered mean the connection is gone: start again. On a weak
  /// network an answer can take long, so it waits 10 seconds, and only two misses in a row count.
  Timer? _pulse;
  void _beat(io.Socket socket) {
    _pulse?.cancel();
    var missed = 0;
    _pulse = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_socket != socket || !connected.value) return;
      var answered = false;
      socket.emitWithAck(
        'sys:ping',
        null,
        ack: (dynamic _) {
          answered = true;
          missed = 0;
        },
      );
      Timer(const Duration(seconds: 10), () {
        if (answered || _socket != socket || !connected.value) return;
        if (++missed < 2) return;
        _close();
        _later();
      });
    });
  }

  void _close() {
    connected.value = false;
    _pulse?.cancel();
    _fresh?.cancel();
    final old = _socket;
    _socket = null;
    old?.dispose();
    for (final done in _asking.toList()) {
      if (!done.isCompleted) done.completeError(_lost());
    }
    _asking.clear();
  }

  Future<void> _open() async {
    _close();
    final String token;
    try {
      token = await _api.accessToken();
    } on ApiException {
      _later();
      return;
    }
    if (!_wanted || _socket != null) return;
    final socket = io.io(
      apiUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .disableReconnection()
          .enableForceNew()
          .setAuth({'token': token, 'lang': _api.lang})
          .build(),
    );
    _socket = socket;
    // Events of a replaced socket must not disturb the new one.
    void lost(dynamic _) {
      if (_socket != socket) return;
      _close();
      _later();
    }

    socket.on('ready', (_) {
      if (_socket != socket) return;
      _attempt = 0;
      connected.value = true;
      // Calls no longer pass over HTTP, where the token used to be renewed, so the socket keeps it fresh:
      // a renewal in the token's last half minute arrives as auth:refresh, and the connection never drops.
      _fresh?.cancel();
      _fresh = Timer.periodic(
        const Duration(seconds: 12),
        (_) => _api.accessToken().ignore(),
      );
      _asked = {};
      _beat(socket);
      _syncWatch();
      for (final id in insideRooms.toList()) {
        ask('space:enter', {'kind': 'room', 'id': id}).catchError((_) {
          insideRooms.remove(id); // no longer a member there
        });
      }
    });
    for (final name in _events) {
      socket.on(name, (dynamic data) {
        if (data is Map) _controller.add((name: name, data: asJson(data)));
      });
    }
    socket.onDisconnect(lost);
    socket.onConnectError(lost);
    socket.connect();
  }

  void _later() {
    if (!_wanted) return;
    _retry?.cancel();
    _retry = Timer(backoff(_attempt++), _open);
  }

  ApiException _lost() => ApiException(
    'OFFLINE',
    _api.lang == 'ar'
        ? 'تعذّر الاتصال. تأكد من الإنترنت ثم حاول مجددًا.'
        : 'Could not connect. Check your internet and try again.',
  );

  /// Sends an event and waits for the server's answer.
  Future<dynamic> ask(String event, Json payload) {
    final socket = _socket;
    final done = Completer<dynamic>();
    if (socket == null || !connected.value) {
      done.completeError(_lost());
      return done.future;
    }
    _asking.add(done);
    socket.emitWithAck(
      event,
      payload,
      ack: (dynamic answer) {
        _asking.remove(done);
        if (done.isCompleted) return;
        final raw = answer is List && answer.isNotEmpty ? answer.first : answer;
        final a = raw is Map ? asJson(raw) : <String, dynamic>{};
        if (a['ok'] == true) {
          done.complete(a['data']);
        } else {
          final e = a['error'] is Map
              ? asJson(a['error'])
              : <String, dynamic>{};
          done.completeError(
            ApiException(
              '${e['code']}',
              '${e['message']}',
              status: e['status'] as int? ?? 400,
              details: e['details'] is Map ? asJson(e['details']) : null,
            ),
          );
        }
      },
    );
    return done.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _asking.remove(done);
        throw _lost();
      },
    );
  }

  /// Follow the online state of people. Each screen owns a [group], so one screen cannot
  /// cancel what another one needs. An open chat is served before the long list.
  void watch(String group, Set<String> userIds) {
    _watching[group] = userIds;
    _syncWatch();
  }

  Future<void> _syncWatch() async {
    final all = {
      ...?_watching['chat'],
      for (final e in _watching.entries) ...e.value,
    }.take(100).toSet();
    if (!connected.value ||
        (all.length == _asked.length && all.containsAll(_asked))) {
      return;
    }
    _asked = all;
    try {
      final rows = await ask('presence:watch', {'userIds': all.toList()});
      for (final row in mapList(rows, (j) => j)) {
        _controller.add((name: 'presence:update', data: row));
      }
    } on ApiException {
      _asked = {}; // asked again with the next change or connection
    }
  }

  void dispose() {
    stop();
    _api.live = null;
    _tokenSub.cancel();
    _controller.close();
    connected.dispose();
  }
}

final socketProvider = Provider<SocketService>((ref) {
  final service = SocketService(ref.watch(apiProvider));
  ref.onDispose(service.dispose);
  return service;
});

/// Runs [onEvent] for live events while the provider that called it is alive.
void listenLive(
  Ref ref,
  void Function(ServerEvent) onEvent, {
  void Function()? onReconnect,
}) {
  final socket = ref.read(socketProvider);
  final sub = socket.events.listen(onEvent);
  void changed() {
    if (socket.connected.value) onReconnect?.call();
  }

  socket.connected.addListener(changed);
  ref.onDispose(() {
    sub.cancel();
    socket.connected.removeListener(changed);
  });
}
