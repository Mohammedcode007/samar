import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';

class SupportScreen extends ConsumerStatefulWidget {
  const SupportScreen({super.key});
  @override
  ConsumerState<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends ConsumerState<SupportScreen> {
  int _version = 0;
  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Future<void> open(String route) async {
      await context.push(route);
      if (mounted) setState(() => _version++);
    }

    return Scaffold(
      appBar: AppBar(title: Text(s('support'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => open('/new-ticket'),
        icon: const Icon(Icons.support_agent),
        label: Text(s('contactUs')),
      ),
      body: PagedList<Json>(
        key: ValueKey(_version),
        path: '/support/tickets',
        parse: (j) => j,
        empty: s('noTickets'),
        builder: (context, t, _) => ListTile(
          leading: Badge(
            isLabelVisible: t['unread'] == true,
            child: const Icon(Icons.confirmation_number_outlined),
          ),
          title: Text(t['subject'] as String),
          subtitle: Text('${t['number']}، ${s('ticket.${t['status']}')}'),
          trailing: Text(
            context.when(
              DateTime.parse(t['lastMessageAt'] as String).toLocal(),
            ),
            style: context.text.bodySmall,
          ),
          onTap: () => open('/support/${t['id']}'),
        ),
      ),
    );
  }
}

class NewTicketScreen extends ConsumerStatefulWidget {
  const NewTicketScreen({super.key});
  @override
  ConsumerState<NewTicketScreen> createState() => _NewTicketScreenState();
}

class _NewTicketScreenState extends ConsumerState<NewTicketScreen> {
  final _subject = TextEditingController(), _text = TextEditingController();
  final _key = newClientId();
  Json? _category;

  @override
  void dispose() {
    _subject.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = asJson(
      await ref.read(apiProvider).post('/support/tickets', {
        'category': _category!['key'],
        'subject': _subject.text.trim(),
        'text': _text.text.trim(),
        'clientId': _key,
      }),
    );
    if (mounted) {
      context.pushReplacement('/support/${asJson(t['ticket'])['id']}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final ready =
        _category != null &&
        _subject.text.trim().length >= 3 &&
        _text.text.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(s('contactUs'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s('problemKind')),
            trailing: Text(
              _category == null ? s('choose') : localName(_category!, s.arabic),
            ),
            onTap: () async {
              try {
                final list = mapList(
                  await ref.read(apiProvider).get('/support/categories'),
                  (j) => j,
                );
                if (!context.mounted) return;
                final pick = await choose<int>(context, [
                  for (final (i, c) in list.indexed)
                    (value: i, label: localName(c, s.arabic), icon: null),
                ], title: s('problemKind'));
                if (pick != null) setState(() => _category = list[pick]);
              } catch (e) {
                if (context.mounted) toast(context, errorText(context, e));
              }
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _subject,
            maxLength: 120,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: s('subject')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 4,
            maxLines: 10,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: s('describeProblem')),
          ),
          const SizedBox(height: 16),
          BusyButton(label: s('send'), onPressed: ready ? _send : null),
        ],
      ),
    );
  }
}

class TicketScreen extends ConsumerStatefulWidget {
  const TicketScreen(this.id, {super.key});
  final String id;
  @override
  ConsumerState<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends ConsumerState<TicketScreen> {
  Json? _thread;
  Object? _error;
  bool _typing = false;
  DateTime _typingSent = DateTime(0);
  Timer? _typingTimer;
  StreamSubscription<ServerEvent>? _live;
  final _text = TextEditingController();
  Api get _api => ref.read(apiProvider);
  String get _path => '/support/tickets/${widget.id}';

  @override
  void initState() {
    super.initState();
    _load();
    _live = ref.read(socketProvider).events.listen((e) {
      if (e.data['ticketId'] != widget.id) return;
      if (e.name == 'support:message') _load();
      if (e.name == 'support:typing') {
        setState(() => _typing = true);
        _typingTimer?.cancel();
        _typingTimer = Timer(const Duration(seconds: 5), () {
          if (mounted) setState(() => _typing = false);
        });
      }
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    _typingTimer?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = asJson(await _api.get(_path));
      if (mounted) {
        setState(() {
          _thread = t;
          _typing = false;
        });
      }
    } catch (e) {
      if (mounted && _thread == null) setState(() => _error = e);
    }
  }

  Future<void> _send({String? mediaId}) async {
    final text = _text.text.trim();
    if (text.isEmpty && mediaId == null) return;
    final ok = await attempt(context, () async {
      final t = asJson(
        await _api.post('$_path/messages', {
          'text': text,
          'clientId': newClientId(),
          if (mediaId != null) 'mediaId': mediaId,
        }),
      );
      if (mounted) setState(() => _thread = t);
    });
    if (ok) _text.clear();
  }

  Future<void> _photo() async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 88,
    );
    if (f == null || !mounted) return;
    await attempt(context, () async {
      final id = await _api.upload(
        File(f.path),
        purpose: 'support',
        mime: imageMime(f.path),
      );
      await _send(mediaId: id);
    });
  }

  Future<void> _act(String tail, [Object? body]) => attempt(context, () async {
    await _api.post('$_path/$tail', body);
    await _load();
  });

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
    final agent = t['agent'] == null ? null : asJson(t['agent']);
    final closed = t['status'] == 'closed';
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
              _typing
                  ? s('typing')
                  : agent == null
                  ? '${t['number']}'
                  : '${agent['name']}، ${agent['online'] == true ? s('online') : t['number']}',
              style: context.text.bodySmall,
            ),
          ],
        ),
        actions: [
          if (!closed)
            TextButton(
              onPressed: () => _act('close'),
              child: Text(s('solved')),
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
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    child: Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(12),
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .78,
                      ),
                      decoration: BoxDecoration(
                        color: m['from'] == 'user' ? c.mine : c.panel,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m['media'] != null)
                            InkWell(
                              onTap: () => showMedia(
                                context,
                                MediaFile.fromJson(asJson(m['media'])),
                              ),
                              child: Image.network(
                                asJson(m['media'])['thumbUrl'] as String? ??
                                    asJson(m['media'])['url'] as String,
                                height: 160,
                              ),
                            ),
                          Text(
                            m['text'] as String,
                            style: context.text.bodyLarge?.copyWith(
                              color: c.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: closed
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        if (t['rating'] == null) ...[
                          Text(s('rateUs')),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var i = 1; i <= 5; i++)
                                IconButton(
                                  tooltip: context.number(i),
                                  onPressed: () => _act('rate', {'rating': i}),
                                  icon: Icon(
                                    Icons.star_border,
                                    color: c.accentText,
                                  ),
                                ),
                            ],
                          ),
                        ] else
                          Text('${s('thanks')} ${'★' * (t['rating'] as int)}'),
                        OutlinedButton(
                          onPressed: () => _act('reopen'),
                          child: Text(s('reopen')),
                        ),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: s('photo'),
                          onPressed: _photo,
                          icon: const Icon(Icons.image_outlined),
                        ),
                        Expanded(
                          child: TextField(
                            controller: _text,
                            minLines: 1,
                            maxLines: 5,
                            decoration: InputDecoration(hintText: s('write')),
                            onChanged: (_) {
                              final now = DateTime.now();
                              if (now.difference(_typingSent).inSeconds < 3) {
                                return;
                              }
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
