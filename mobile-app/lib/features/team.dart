import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'welcome_screen.dart';

/// My place in the team, or null. What a role may do is decided by the server; this only picks the menu.
final teamProvider = FutureProvider<Json?>((ref) async {
  if (ref.watch(myIdProvider).isEmpty) return null;
  final team = await ref.read(apiProvider).get('/auth/staff');
  return team == null ? null : asJson(team);
});

bool teamCan(Json team, String permission) {
  final all = team['can'] as List;
  return all.contains('*') || all.contains(permission);
}

/// Opens [child] after the password was typed on this phone in the last hours.
class TeamGate extends ConsumerWidget {
  const TeamGate({super.key, required this.builder});
  final Widget Function(Json team) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(teamProvider);
    final team = async.valueOrNull;
    if (async.hasError && team == null) {
      return Scaffold(
        appBar: AppBar(),
        body: ErrorState(
          async.error!,
          onRetry: () => ref.invalidate(teamProvider),
        ),
      );
    }
    if (team == null) {
      return Scaffold(
        appBar: AppBar(),
        body: async.isLoading ? loader : EmptyState(context.s('noResults')),
      );
    }
    final until = team['openUntil'] as String?;
    final open = until != null && DateTime.parse(until).isAfter(DateTime.now());
    return open ? builder(team) : const _Unlock();
  }
}

class _Unlock extends ConsumerStatefulWidget {
  const _Unlock();
  @override
  ConsumerState<_Unlock> createState() => _UnlockState();
}

class _UnlockState extends ConsumerState<_Unlock> {
  final _password = TextEditingController();
  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    await ref.read(apiProvider).post('/auth/staff', {
      'password': _password.text,
    });
    ref.invalidate(teamProvider);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.s('team'))),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Center(child: Logo()),
        const SizedBox(height: 16),
        Text(
          context.s('teamUnlock'),
          textAlign: TextAlign.center,
          style: context.text.bodyMedium,
        ),
        const SizedBox(height: 16),
        PasswordField(_password, label: context.s('password')),
        const SizedBox(height: 16),
        BusyButton(label: context.s('open'), onPressed: _open),
      ],
    ),
  );
}

/// The team's own page in the app: the support queue for everyone who answers, and the rest by permission.
class TeamScreen extends ConsumerWidget {
  const TeamScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    return TeamGate(
      builder: (team) {
        Widget link(IconData icon, String label, String route) => ListTile(
          leading: Icon(icon),
          title: Text(s(label)),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () => context.push(route),
        );
        return Scaffold(
          appBar: AppBar(title: Text(s('team'))),
          body: ListView(
            padding: const EdgeInsets.only(top: 6, bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Precious(
                  child: Row(
                    children: [
                      const Icon(Icons.verified_user_outlined, size: 30),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              team['name'] as String,
                              style: context.text.titleLarge?.copyWith(
                                color: Precious.light,
                              ),
                            ),
                            Text(s('team.${team['role']}')),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Panel(
                children: [
                  if (teamCan(team, 'support.read'))
                    link(Icons.support_agent, 'teamInbox', '/team/support'),
                  if (teamCan(team, 'users.read'))
                    link(Icons.people_outline, 'teamUsers', '/team/users'),
                  if (teamCan(team, 'reports.read'))
                    link(Icons.flag_outlined, 'teamReports', '/team/reports'),
                  if (teamCan(team, 'catalog.write'))
                    ListTile(
                      leading: const Icon(Icons.campaign_outlined),
                      title: Text(s('teamAnnounce')),
                      onTap: () => _announce(context, ref),
                    ),
                ],
              ),
              if (teamCan(team, 'spaces.manage'))
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 8,
                  ),
                  child: Text(
                    s('teamRoomsNote'),
                    style: context.text.bodySmall,
                  ),
                ),
              Panel(
                children: [
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: Text(s('teamLock')),
                    onTap: () => attempt(context, () async {
                      await ref.read(apiProvider).delete('/auth/staff');
                      ref.invalidate(teamProvider);
                    }),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _announce(BuildContext context, WidgetRef ref) async {
    final s = context.s;
    final title = await askText(context, s('announceTitle'), maxLength: 120);
    if (title == null || !context.mounted) return;
    final body = await askText(
      context,
      s('announceBody'),
      maxLength: 1000,
      maxLines: 5,
    );
    if (body == null || !context.mounted) return;
    await attempt(
      context,
      () => ref.read(apiProvider).post('/admin/catalog/announcements', {
        'titleAr': title,
        'titleEn': title,
        'bodyAr': body,
        'bodyEn': body,
      }),
      done: s('announced'),
    );
  }
}

/// Every question waiting for an answer. New ones appear by themselves.
class TeamInboxScreen extends ConsumerStatefulWidget {
  const TeamInboxScreen({super.key});
  @override
  ConsumerState<TeamInboxScreen> createState() => _TeamInboxState();
}

class _TeamInboxState extends ConsumerState<TeamInboxScreen> {
  String _status = 'open';
  int _version = 0;
  late final StreamSubscription<ServerEvent> _live = ref
      .read(socketProvider)
      .events
      .listen((e) {
        if (e.name == 'support:inbox' && mounted) setState(() => _version++);
      });

  @override
  void initState() {
    super.initState();
    _live; // starts listening now
  }

  @override
  void dispose() {
    _live.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return TeamGate(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(s('teamInbox'))),
        body: Column(
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final x in const ['open', 'pending', 'closed'])
                  ChoiceChip(
                    label: Text(s('ticket.$x')),
                    selected: _status == x,
                    onSelected: (_) => setState(() => _status = x),
                  ),
              ],
            ),
            Expanded(
              child: PagedList<Json>(
                key: ValueKey('$_status$_version'),
                path: '/admin/support/tickets',
                query: {'status': _status},
                parse: (j) => j,
                empty: s('inboxEmpty'),
                builder: (context, t, _) {
                  final u = t['user'] == null ? null : asJson(t['user']);
                  final urgent = const [
                    'high',
                    'urgent',
                  ].contains(t['priority']);
                  return ListTile(
                    leading: Avatar(
                      name: u?['displayName'] as String? ?? '؟',
                      size: 42,
                    ),
                    title: Text(
                      t['subject'] as String,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.titleMedium,
                    ),
                    subtitle: Text(
                      [
                        u?['displayName'] ?? '',
                        context.when(
                          DateTime.parse(t['lastMessageAt'] as String)
                              .toLocal(),
                        ),
                      ].join('، '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (urgent)
                          Icon(
                            Icons.priority_high,
                            size: 18,
                            color: context.colors.warm,
                          ),
                        if (t['unread'] == true) const Badge(),
                      ],
                    ),
                    onTap: () async {
                      await context.push('/team/support/${t['id']}');
                      if (mounted) setState(() => _version++);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One conversation with a person who asked for help, from the team's side.
class TeamTicketScreen extends ConsumerStatefulWidget {
  const TeamTicketScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<TeamTicketScreen> createState() => _TeamTicketState();
}

class _TeamTicketState extends ConsumerState<TeamTicketScreen> {
  Json? _thread;
  Object? _error;
  DateTime _typingSent = DateTime(0);
  final _text = TextEditingController();
  late final StreamSubscription<ServerEvent> _live = ref
      .read(socketProvider)
      .events
      .listen((e) {
        if (e.name == 'support:inbox' && e.data['ticketId'] == widget.id) {
          _load();
        }
      });
  Api get _api => ref.read(apiProvider);
  String get _path => '/admin/support/tickets/${widget.id}';

  @override
  void initState() {
    super.initState();
    _live; // starts listening now
    _load();
  }

  @override
  void dispose() {
    _live.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = asJson(await _api.get(_path));
      if (mounted) setState(() => _thread = t);
    } catch (e) {
      if (mounted && _thread == null) setState(() => _error = e);
    }
  }

  Future<void> _send({bool internal = false}) async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final ok = await attempt(context, () async {
      final t = asJson(
        await _api.post('$_path/messages', {
          'text': text,
          'internal': internal,
        }),
      );
      if (mounted) setState(() => _thread = t);
    });
    if (ok) _text.clear();
  }

  Future<void> _change(Json body) => attempt(context, () async {
    await _api.patch(_path, body);
    await _load();
  }, done: context.s('saved'));

  Future<void> _menu(Json t) async {
    final s = context.s;
    final closed = t['status'] == 'closed';
    final pick = await choose<String>(context, [
      (value: 'replies', label: s('savedReplies'), icon: Icons.quickreply),
      if (t['user'] != null)
        (value: 'profile', label: s('viewProfile'), icon: Icons.person_outline),
      (value: 'note', label: s('internalNote'), icon: Icons.sticky_note_2),
      (value: 'priority', label: s('priority'), icon: Icons.flag_outlined),
      (
        value: 'close',
        label: s(closed ? 'reopen' : 'closeTicket'),
        icon: closed ? Icons.refresh : Icons.check,
      ),
    ]);
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'replies':
        final all = mapList(await _api.get('/admin/support/replies'), (j) => j);
        if (!mounted) return;
        final text = await choose<String>(context, [
          for (final r in all)
            (
              value: r['text'] as String,
              label: r['title'] as String,
              icon: null,
            ),
        ], title: s('savedReplies'));
        if (text != null) _text.text = text;
      case 'profile':
        context.push('/users/${asJson(t['user'])['id']}');
      case 'note':
        final text = await askText(context, s('internalNote'), maxLines: 4);
        if (text == null || !mounted) return;
        await attempt(context, () async {
          await _api.post('$_path/messages', {'text': text, 'internal': true});
          await _load();
        });
      case 'priority':
        final p = await choose<String>(context, [
          for (final x in const ['low', 'normal', 'high', 'urgent'])
            (value: x, label: s('priority.$x'), icon: null),
        ], selected: t['priority'] as String);
        if (p != null) await _change({'priority': p});
      case 'close':
        await _change({'status': closed ? 'open' : 'closed'});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final c = context.colors;
    final thread = _thread;
    if (thread == null) {
      return Scaffold(
        appBar: AppBar(),
        body: _error == null
            ? loader
            : ErrorState(
                _error!,
                onRetry: () {
                  setState(() => _error = null);
                  _load();
                },
              ),
      );
    }
    final t = asJson(thread['ticket']);
    final u = t['user'] == null ? null : asJson(t['user']);
    final messages = mapList(thread['messages'], (j) => j).reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t['subject'] as String,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleMedium,
            ),
            Text(
              '${u?['displayName'] ?? ''}، ${t['number']}',
              style: context.text.bodySmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).showMenuTooltip,
            icon: const Icon(Icons.more_vert),
            onPressed: () => _menu(t),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              reverse: true,
              padding: const EdgeInsets.all(12),
              children: [
                for (final m in messages)
                  Align(
                    alignment: m['from'] == 'user'
                        ? AlignmentDirectional.centerStart
                        : AlignmentDirectional.centerEnd,
                    child: Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(11),
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .78,
                      ),
                      decoration: BoxDecoration(
                        color: m['from'] == 'user' ? c.panel : c.mine,
                        borderRadius: BorderRadius.circular(16),
                        border: m['internal'] == true
                            ? Border.all(color: c.warm)
                            : null,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m['internal'] == true)
                            Text(
                              s('internalNote'),
                              style: context.text.labelSmall?.copyWith(
                                color: c.warm,
                              ),
                            ),
                          if (m['media'] != null)
                            InkWell(
                              onTap: () => showMedia(
                                context,
                                MediaFile.fromJson(asJson(m['media'])),
                              ),
                              child: Image.network(
                                asJson(m['media'])['thumbUrl'] as String? ??
                                    asJson(m['media'])['url'] as String,
                                height: 150,
                              ),
                            ),
                          Text(m['text'] as String),
                          Text(
                            [
                              if (m['agentName'] != null) m['agentName'],
                              context.time(
                                DateTime.parse(m['createdAt'] as String)
                                    .toLocal(),
                              ),
                            ].join('، '),
                            style: context.text.labelSmall?.copyWith(
                              color: c.dim,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (t['status'] == 'closed')
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(s('ticket.closed'), style: context.text.bodySmall),
              ),
            )
          else
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _text,
                        minLines: 1,
                        maxLines: 5,
                        decoration: InputDecoration(hintText: s('write')),
                        onChanged: (_) {
                          final now = DateTime.now();
                          if (now.difference(_typingSent).inSeconds < 3) return;
                          _typingSent = now;
                          _api.post('$_path/typing').ignore();
                        },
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
        ],
      ),
    );
  }
}

class TeamUsersScreen extends StatefulWidget {
  const TeamUsersScreen({super.key});
  @override
  State<TeamUsersScreen> createState() => _TeamUsersState();
}

class _TeamUsersState extends State<TeamUsersScreen> {
  String _q = '';
  int _version = 0;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return TeamGate(
      builder: (_) => Scaffold(
        appBar: AppBar(
          title: TextField(
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(hintText: s('teamSearch')),
            onSubmitted: (v) => setState(() => _q = v.trim()),
          ),
        ),
        body: PagedList<Json>(
          key: ValueKey(_version),
          path: '/admin/users',
          query: {if (_q.isNotEmpty) 'q': _q},
          parse: (j) => j,
          empty: s('noResults'),
          builder: (context, u, _) => ListTile(
            leading: Avatar(
              name: u['displayName'] as String,
              url: u['avatarUrl'] as String?,
              lit: u['online'] == true,
            ),
            title: NameText(
              u['displayName'] as String,
              verified: u['verified'] == true,
            ),
            subtitle: Text('@${u['username']} · ${u['publicId']}'),
            trailing: u['status'] == 'active'
                ? null
                : Text(
                    s('status.${u['status']}'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
            onTap: () async {
              await context.push('/team/users/${u['id']}');
              if (mounted) setState(() => _version++);
            },
          ),
        ),
      ),
    );
  }
}

/// Everything the team may do to one account. Each action asks for a reason and is written in the log.
class TeamUserScreen extends ConsumerStatefulWidget {
  const TeamUserScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<TeamUserScreen> createState() => _TeamUserState();
}

class _TeamUserState extends ConsumerState<TeamUserScreen> {
  late Future<dynamic> _data = _api.get('/admin/users/${widget.id}');
  Api get _api => ref.read(apiProvider);
  String get _path => '/admin/users/${widget.id}';

  /// Asks why, then does it and shows the new state.
  Future<void> _do(Future<dynamic> Function(String reason) action) async {
    final s = context.s;
    final reason = await askText(context, s('reason'), hint: s('reasonHint'));
    if (reason == null || !mounted) return;
    if (reason.length < 3) return toast(context, s('reasonHint'));
    await attempt(context, () => action(reason), done: s('done'));
    if (mounted) setState(() => _data = _api.get(_path));
  }

  Future<void> _coins() async {
    final s = context.s;
    final text = await askText(
      context,
      s('coinsAmount'),
      hint: s('coinsAmountHint'),
      maxLength: 9,
    );
    final amount = int.tryParse(text ?? '');
    if (text == null || !mounted) return;
    if (amount == null || amount == 0) {
      return toast(context, s('coinsAmountHint'));
    }
    final key = newClientId();
    await _do(
      (reason) => _api.post('/admin/wallet/adjust', {
        'userId': widget.id,
        'amount': amount,
        'reason': reason,
        'idempotencyKey': key,
      }),
    );
  }

  /// Coins that were paid for outside the app; they count as purchased.
  Future<void> _charge() async {
    final s = context.s;
    final text = await askText(context, s('coinsAmount'), maxLength: 8);
    final coins = int.tryParse(text ?? '');
    if (coins == null || coins < 1 || !mounted) return;
    final note = await askText(context, s('payNote'), hint: s('reasonHint'));
    if (note == null || !mounted) return;
    await attempt(
      context,
      () => _api.post('/admin/wallet/charge', {
        'account': widget.id,
        'coins': coins,
        'note': note,
        'idempotencyKey': newClientId(),
      }),
      done: s('done'),
    );
  }

  Future<void> _limits(Json user) async {
    final now = {
      for (final l in mapList(user['limits'], (l) => l)) '${l['feature']}',
    };
    final pick = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _LimitsDialog(now),
    );
    if (pick == null || !mounted) return;
    await _do(
      (reason) => _api.post('$_path/limits', {
        'features': pick.toList(),
        'hours': 0,
        'reason': reason,
      }),
    );
  }

  Future<void> _badge() async {
    final s = context.s;
    await attempt(context, () async {
      final page = asJson(
        await _api.get('/admin/catalog/badges', query: {'limit': 100}),
      );
      if (!mounted) return;
      final id = await choose<String>(context, [
        for (final b in mapList(page['items'], (j) => j))
          if (b['scope'] == 'global')
            (
              value: b['id'] as String,
              label: '${b['icon']} ${localName(b, s.arabic)}',
              icon: null,
            ),
      ], title: s('giveBadge'));
      if (id == null || !mounted) return;
      await _do(
        (reason) => _api.post('/admin/user-badges', {
          'userId': widget.id,
          'badgeId': id,
          'reason': reason,
        }),
      );
    });
  }

  Future<void> _password() async {
    final s = context.s;
    Json? made;
    await _do(
      (reason) async =>
          made = asJson(await _api.post('$_path/password', {'reason': reason})),
    );
    final m = made;
    if (m == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s('tempPassword')),
        content: SelectableText('${m['username']}\n${m['password']}'),
        actions: [
          TextButton(
            onPressed: () =>
                Clipboard.setData(ClipboardData(text: '${m['password']}')),
            child: Text(s('copy')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s('done')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return TeamGate(
      builder: (team) => Scaffold(
        appBar: AppBar(title: Text(s('teamUser'))),
        body: FutureBuilder<dynamic>(
          future: _data,
          builder: (context, snap) {
            if (snap.hasError) {
              return ErrorState(
                snap.error!,
                onRetry: () => setState(() => _data = _api.get(_path)),
              );
            }
            if (!snap.hasData) return loader;
            final data = asJson(snap.data);
            final u = asJson(data['user']);
            final activity = asJson(data['activity']);
            final active = u['status'] == 'active';
            final quiet =
                u['messagingRestrictedUntil'] != null &&
                DateTime.parse(u['messagingRestrictedUntil'] as String)
                    .isAfter(DateTime.now());
            Widget act(IconData icon, String label, VoidCallback run) =>
                ListTile(
                  leading: Icon(icon),
                  title: Text(s(label)),
                  onTap: run,
                );
            Future<dynamic> status(String to, String reason, [int? days]) =>
                _api.post('$_path/status', {
                  'status': to,
                  'reason': reason,
                  if (days != null)
                    'until': DateTime.now()
                        .toUtc()
                        .add(Duration(days: days))
                        .toIso8601String(),
                });
            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                const SizedBox(height: 8),
                Center(
                  child: Avatar(
                    name: u['displayName'] as String,
                    url: u['avatarUrl'] as String?,
                    size: 72,
                  ),
                ),
                const SizedBox(height: 8),
                NameText(
                  u['displayName'] as String,
                  verified: u['verified'] == true,
                  center: true,
                  style: context.text.headlineMedium,
                ),
                Text(
                  '@${u['username']} · ${u['publicId']}',
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: context.text.bodySmall,
                ),
                Text(
                  [
                    s('status.${u['status']}'),
                    '${s('friends')} ${context.number(activity['friends'] as int)}',
                    '${s('messages')} ${context.number(activity['messagesSent'] as int)}',
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall,
                ),
                const SizedBox(height: 8),
                Panel(
                  children: [
                    act(
                      Icons.person_outline,
                      'viewProfile',
                      () => context.push('/users/${widget.id}'),
                    ),
                    if (teamCan(team, 'wallet.adjust'))
                      act(Icons.add_card, 'chargeCoins', _charge),
                    if (teamCan(team, 'wallet.adjust'))
                      act(Icons.monetization_on_outlined, 'giveCoins', _coins),
                    if (teamCan(team, 'badges.assign'))
                      act(Icons.military_tech_outlined, 'giveBadge', _badge),
                    if (teamCan(team, 'users.verify'))
                      act(
                        Icons.verified_outlined,
                        u['verified'] == true ? 'unverify' : 'verify',
                        () => _do(
                          (reason) => _api.post('$_path/verify', {
                            'verified': u['verified'] != true,
                            'reason': reason,
                          }),
                        ),
                      ),
                    if (teamCan(team, 'users.password'))
                      act(Icons.key_outlined, 'tempPassword', _password),
                  ],
                ),
                if (teamCan(team, 'users.moderate'))
                  Panel(
                    children: [
                      act(Icons.tune, 'limitFeatures', () => _limits(u)),
                      act(
                        Icons.volume_off_outlined,
                        quiet ? 'unrestrict' : 'restrictDay',
                        () => _do(
                          (reason) => _api.post('$_path/restrict', {
                            'until': quiet
                                ? null
                                : DateTime.now()
                                      .toUtc()
                                      .add(const Duration(days: 1))
                                      .toIso8601String(),
                            'reason': reason,
                          }),
                        ),
                      ),
                      if (active) ...[
                        act(
                          Icons.pause_circle_outline,
                          'suspendWeek',
                          () => _do((r) => status('suspended', r, 7)),
                        ),
                        act(
                          Icons.block,
                          'banAccount',
                          () => _do((r) => status('banned', r)),
                        ),
                      ] else
                        act(
                          Icons.check_circle_outline,
                          'reactivate',
                          () => _do((r) => status('active', r)),
                        ),
                    ],
                  ),
                for (final r in mapList(data['reports'], (j) => j))
                  ListTile(
                    leading: const Icon(Icons.flag_outlined),
                    title: Text(s('reason.${r['reason']}')),
                    subtitle: Text(r['details'] as String),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _LimitsDialog extends StatefulWidget {
  const _LimitsDialog(this.now);
  final Set<String> now;
  @override
  State<_LimitsDialog> createState() => _LimitsDialogState();
}

class _LimitsDialogState extends State<_LimitsDialog> {
  late final _off = {...widget.now};
  static const _features = [
    'chat', 'rooms', 'groups', 'create', 'audio', 'stories', 'tweets', //
    'gifts', 'store', 'profile', 'media', 'social', 'games',
  ];
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.s('limitFeatures')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in _features)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.s('feature.$f')),
              value: _off.contains(f),
              onChanged: (v) =>
                  setState(() => v == true ? _off.add(f) : _off.remove(f)),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.s('cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _off),
        child: Text(context.s('save')),
      ),
    ],
  );
}

class TeamReportsScreen extends ConsumerStatefulWidget {
  const TeamReportsScreen({super.key});
  @override
  ConsumerState<TeamReportsScreen> createState() => _TeamReportsState();
}

class _TeamReportsState extends ConsumerState<TeamReportsScreen> {
  Future<void> _open(Json team, Json r, VoidCallback remove) async {
    final s = context.s;
    final pick = await choose<String>(context, [
      if (r['reported'] != null)
        (value: 'user', label: s('teamUser'), icon: Icons.person_outline),
      if (teamCan(team, 'reports.resolve')) ...[
        (value: 'actioned', label: s('reportResolved'), icon: Icons.check),
        (value: 'dismissed', label: s('reportDismissed'), icon: Icons.close),
      ],
    ], title: s('reason.${r['reason']}'));
    if (pick == null || !mounted) return;
    if (pick == 'user') {
      context.push('/team/users/${asJson(r['reported'])['id']}');
      return;
    }
    if (await attempt(
      context,
      () => ref.read(apiProvider).post('/admin/reports/${r['id']}/resolve', {
        'status': pick,
      }),
      done: s('done'),
    )) {
      remove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return TeamGate(
      builder: (team) => Scaffold(
        appBar: AppBar(title: Text(s('teamReports'))),
        body: PagedList<Json>(
          path: '/admin/reports',
          parse: (j) => j,
          empty: s('inboxEmpty'),
          builder: (context, r, remove) {
            final reported = r['reported'] == null
                ? null
                : asJson(r['reported']);
            final snapshot = r['snapshot'] is Map
                ? asJson(r['snapshot'])['text'] as String?
                : null;
            return ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: Text(
                '${s('reason.${r['reason']}')}، ${reported?['displayName'] ?? r['targetType']}',
              ),
              subtitle: Text(
                [
                  if (snapshot != null && snapshot.isNotEmpty) '«$snapshot»',
                  if ((r['details'] as String).isNotEmpty) r['details'],
                  context.when(
                    DateTime.parse(r['createdAt'] as String).toLocal(),
                  ),
                ].join('\n'),
              ),
              onTap: () => _open(team, r, remove),
            );
          },
        ),
      ),
    );
  }
}
