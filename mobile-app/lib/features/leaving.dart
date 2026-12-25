import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/chat_lock.dart';
import '../core/api.dart';
import '../core/background.dart';
import '../core/models.dart';
import '../core/push.dart';
import '../core/router.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../fx/sounds.dart';
import '../shared/widgets.dart';
import 'chat_state.dart';
import 'chats_screen.dart';
import 'spaces_state.dart';
import 'unseen.dart';

/// Wraps the main screens: keeps the app working when it goes out of sight, tells about what arrives then, and
/// asks before the back button closes it.
class StayAlive extends ConsumerStatefulWidget {
  const StayAlive({
    super.key,
    required this.atHome,
    required this.goHome,
    required this.child,
  });

  /// Back goes to the first tab, and only from there out of the app.
  final bool atHome;
  final VoidCallback goHome;
  final Widget child;
  @override
  ConsumerState<StayAlive> createState() => _StayAliveState();
}

class _StayAliveState extends ConsumerState<StayAlive>
    with WidgetsBindingObserver {
  late final Background _background = ref.read(backgroundProvider);
  late final StreamSubscription<ServerEvent> _live;
  bool _away = false, _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _live = ref.read(socketProvider).events.listen(_arrived);
    _background
      ..listen()
      ..askPermission();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  /// The account speaks the language of the app (help, notices), and a build without its Android part says so.
  Future<void> _check() async {
    final api = ref.read(apiProvider);
    final me = ref.read(meProvider);
    if (me != null && me.lang != api.lang) {
      api.patch('/users/me', {'lang': api.lang}).ignore();
    }
    if (Background.supported && !await _background.ready() && mounted) {
      toast(context, context.s('bgMissing'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _live.cancel();
    _background.stop(); // signed out: nothing is left to wait for
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden && !_away) {
      _away = true;
      if (_background.enabled) {
        _background.start(context.s('app'), context.s('workingBehind'));
      }
    } else if (state == AppLifecycleState.resumed && _away) {
      _away = false;
      _background.stop();
    }
  }

  /// With the app out of sight the phone shows a notice for what would have been seen on the screen.
  Future<void> _arrived(ServerEvent e) async {
    // A call rings on the screen at once, and as a notice when the app is out of sight.
    if (e.name == 'call:incoming') {
      final id = e.data['id'] as String;
      pushRoutes.add('/calls/$id');
      if (_away && _background.enabled && mounted) {
        await _background.notice(
          tag: 'call:$id',
          title: asJson(e.data['peer'])['displayName'] as String? ?? '',
          text: context.s('callIncoming'),
          route: '/calls/$id',
          channel: toneChannel(_prefs['noticeTone'] as String?),
        );
      }
      return;
    }
    if (!_away) return _ring(e);
    if (!_background.enabled || !mounted) return;
    final s = context.s;
    final myId = ref.read(myIdProvider);
    final unseen = ref.read(unseenProvider);
    switch (e.name) {
      case 'message:new':
        final m = Message.fromJson(asJson(e.data['message']));
        if (m.senderId == myId || m.type == 'system') return;
        final chat = ref
            .read(chatsProvider)
            .valueOrNull
            ?.where((c) => c.id == m.conversationId)
            .firstOrNull;
        if (chat?.muted == true) return;
        // A locked chat: no name and no words on the lock screen.
        final hidden = ref.read(chatLockProvider).locked(m.conversationId);
        await _background.notice(
          tag: m.conversationId,
          title: hidden
              ? s('newMessage')
              : chat?.peer.displayName ?? s('newMessage'),
          text: hidden ? s('lockedChatNotice') : messagePreview(context, m),
          route: '/chats/${m.conversationId}',
          channel: toneChannel(_prefs['messageTone'] as String?),
        );
      case 'group:message:new':
        final m = Message.fromSpace(asJson(e.data['message']));
        final group = ref
            .read(mySpacesProvider('group'))
            .valueOrNull
            ?.where((g) => g.id == e.data['id'])
            .firstOrNull;
        if (m.senderId == myId ||
            m.type == 'system' ||
            unseen.contains(m.senderId) ||
            group == null ||
            group.silent) {
          return;
        }
        await _background.notice(
          tag: group.id,
          title: group.name,
          text: '${m.sender?.displayName ?? ''}: ${messagePreview(context, m)}',
          route: group.path,
          channel: toneChannel(_prefs['messageTone'] as String?),
        );
      // With Firebase the phone already gets these from the server.
      case 'notification:new' when !pushReady:
        try {
          final page = asJson(
            await ref
                .read(apiProvider)
                .get('/notifications', query: {'limit': 1}),
          );
          final n = mapList(page['items'], (j) => j).firstOrNull;
          if (n == null || !_away || !mounted) return;
          final data = asJson(n['data']);
          final actor = n['actor'] == null
              ? null
              : asJson(n['actor'])['displayName'] as String?;
          final key = 'n.${data['event'] ?? n['kind']}';
          await _background.notice(
            tag: n['id'] as String,
            title: actor ?? data['name'] as String? ?? s('app'),
            text: s(s.has(key) ? key : 'notifications'),
            route: data['route'] as String? ?? '/notifications',
            channel: toneChannel(_prefs['noticeTone'] as String?),
          );
        } on ApiException {
          // It waits in the list of notifications.
        }
    }
  }

  Json get _prefs => ref.read(meProvider)?.notifications ?? const {};

  /// With the app on the screen: a short sound and a light buzz for a private message or a notice,
  /// as the person chose them in the settings. Nothing for the chat that is open right now.
  void _ring(ServerEvent e) {
    final prefs = _prefs;
    final sound = prefs['inAppSound'] != false,
        buzz = prefs['vibrate'] != false;
    if (!sound && !buzz) return;
    String? tone;
    switch (e.name) {
      case 'message:new':
        final m = Message.fromJson(asJson(e.data['message']));
        if (m.senderId == ref.read(myIdProvider) || m.type == 'system') return;
        if (_watching('/chats/${m.conversationId}')) return;
        final chat = ref
            .read(chatsProvider)
            .valueOrNull
            ?.where((c) => c.id == m.conversationId)
            .firstOrNull;
        if (chat?.muted == true) return;
        tone = prefs['messageTone'] as String? ?? 'pop';
      case 'notification:new' when e.data['kind'] != 'message':
        tone = prefs['noticeTone'] as String? ?? 'chime';
      default:
        return;
    }
    if (sound) ToneAudio.play(tone);
    if (buzz && tone != 'none') HapticFeedback.lightImpact();
  }

  bool _watching(String path) {
    try {
      return ref
              .read(routerProvider)
              .routerDelegate
              .currentConfiguration
              .uri
              .path ==
          path;
    } catch (_) {
      return false;
    }
  }

  Future<void> _leave() async {
    if (!widget.atHome) return widget.goHome();
    if (_asking) return;
    if (_background.choice == WhenLeaving.stay) return _background.minimize();
    if (_background.choice == WhenLeaving.close) return _close();
    _asking = true;
    final pick = await showDialog<(WhenLeaving?, bool)>(
      context: context,
      builder: (_) => const _LeaveDialog(),
    );
    _asking = false;
    if (pick == null || !mounted) return;
    final (what, always) = pick;
    if (what == null) return signOut(context, ref);
    if (always) _background.choice = what;
    what == WhenLeaving.stay ? await _background.minimize() : await _close();
  }

  Future<void> _close() async {
    ref.read(socketProvider).stop();
    await _background.stop();
    await _background.close();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !Background.supported,
    onPopInvokedWithResult: (gone, _) {
      if (!gone) _leave();
    },
    child: widget.child,
  );
}

class _LeaveDialog extends StatefulWidget {
  const _LeaveDialog();
  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  bool _always = false;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      title: Text(s('leaveAppTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s('leaveAppBody')),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, (WhenLeaving.stay, _always)),
            child: Text(s('stayBehind')),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () =>
                Navigator.pop(context, (WhenLeaving.close, _always)),
            child: Text(s('closeApp')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, (null, false)),
            child: Text(
              s('logout'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s('rememberChoice'), style: context.text.bodySmall),
            value: _always,
            onChanged: (v) => setState(() => _always = v ?? false),
          ),
        ],
      ),
    );
  }
}

/// Signing out also goes out of every public room; groups and roles stay. The server does it.
Future<void> signOut(BuildContext context, WidgetRef ref) async {
  final s = context.s;
  if (!await confirm(context, s('logout'), s('logoutBody')) ||
      !context.mounted) {
    return;
  }
  await attempt(context, ref.read(sessionProvider.notifier).logout);
}

Future<void> chooseLeaving(BuildContext context, WidgetRef ref) async {
  final background = ref.read(backgroundProvider);
  final pick = await choose<WhenLeaving>(
    context,
    [
      for (final w in WhenLeaving.values)
        (value: w, label: context.s('leaving.${w.name}'), icon: null),
    ],
    title: context.s('workBehind'),
    selected: background.choice,
  );
  if (pick == null || !context.mounted) return;
  background.choice = pick;
  if (pick != WhenLeaving.close &&
      await confirm(
        context,
        context.s('batteryTitle'),
        context.s('batteryBody'),
        action: context.s('openSettings'),
      )) {
    await background.openSettings();
  }
}
