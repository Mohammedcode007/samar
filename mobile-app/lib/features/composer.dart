import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../core/api.dart';
import '../core/message_log.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'emoji.dart';
import 'chat_state.dart';
import 'gifts.dart';
import 'growth.dart' show featuresProvider;
import 'shared_post.dart';

final stickersProvider = FutureProvider<List<Json>>(
  (ref) async =>
      mapList(await ref.read(apiProvider).get('/store/stickers'), (j) => j),
);

/// The writing bar of chats, rooms and groups.
/// A person to mention in a room's composer, asked from the message menu ("mention").
final mentionRequest = ValueNotifier<UserCard?>(null);

class Composer extends ConsumerStatefulWidget {
  const Composer({
    super.key,
    required this.place,
    required this.placeId,
    required this.draftKey,
    required this.onTyping,
    required this.onSent,
    required this.onEdit,
    this.quoted,
    this.editing,
    required this.onCancel,
    this.quotedText = '',
    this.giftTo,
    this.giftToName,
    this.pickGiftTarget,
    this.canAnnounce = false,
  });

  final String place, placeId, draftKey, quotedText;
  final VoidCallback onTyping, onSent, onCancel;
  final Future<void> Function(String text) onEdit;
  final Message? quoted, editing;

  /// In a chat the gift goes to the other person; in a room someone is chosen first.
  final String? giftTo, giftToName;
  final Future<UserCard?> Function()? pickGiftTarget;
  final bool canAnnounce;

  @override
  ConsumerState<Composer> createState() => _ComposerState();
}

class _ComposerState extends ConsumerState<Composer> {
  final _input = TextEditingController();

  /// @username → id, for people picked from the suggestions or the message menu.
  final _mentioned = <String, String>{};

  void _mention(UserCard u) => _mentioned[u.username] = u.id;

  /// The team's switches (dashboard ← settings): photos, video, voice and files, per place.
  bool _on(String kind) {
    final send = ref.watch(featuresProvider).valueOrNull?['send'];
    final place = switch (widget.place) {
      'chat' => 'private',
      'room' => 'rooms',
      _ => 'groups',
    };
    final here = send is Map ? send[place] : null;
    return here is! Map || here[kind] != false;
  }

  void _mentionAsked() {
    final u = mentionRequest.value;
    if (u == null || widget.place == 'chat') return;
    mentionRequest.value = null;
    _mention(u);
    final before = _input.text;
    final gap = before.isEmpty || before.endsWith(' ') ? '' : ' ';
    _input.text = '$before$gap@${u.username} ';
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    _focus.requestFocus();
  }

  /// The people still named in the text when it is sent.
  List<String> _mentionsIn(String text) => [
    for (final e in _mentioned.entries)
      if (RegExp('@${RegExp.escape(e.key)}(?![\\w.])').hasMatch(text)) e.value,
  ];
  final _focus = FocusNode();
  final _recorder = AudioRecorder();
  DateTime? _recordingSince;

  /// The emoji panel stands where the keyboard was.
  bool _emojis = false;
  Timer? _tick;
  Store get _store => ref.read(storeProvider);

  @override
  void initState() {
    super.initState();
    _input.text = _store.read<String>(widget.draftKey) ?? '';
    _input.addListener(_changed);
    mentionRequest.addListener(_mentionAsked);
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (old.editing?.id != widget.editing?.id) {
      _input.text = widget.editing != null
          ? widget.editing!.text
          : _store.read<String>(widget.draftKey) ?? '';
      if (widget.editing != null) _focus.requestFocus();
    } else if (old.quoted?.id != widget.quoted?.id && widget.quoted != null) {
      _focus.requestFocus();
    }
  }

  @override
  void dispose() {
    mentionRequest.removeListener(_mentionAsked);
    _tick?.cancel();
    _recorder.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toggleEmojis() {
    if (_emojis) {
      setState(() => _emojis = false);
      _focus.requestFocus();
    } else {
      _focus.unfocus();
      setState(() => _emojis = true);
    }
  }

  /// Writes the emoji where the cursor stands, or at the end.
  void _putEmoji(String emoji) {
    final text = _input.text;
    final sel = _input.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    _input.text = text.replaceRange(start, end, emoji);
    _input.selection = TextSelection.collapsed(offset: start + emoji.length);
  }

  void _changed() {
    if (widget.editing == null) {
      _store.write(widget.draftKey, _input.text.isEmpty ? null : _input.text);
    }
    if (_input.text.isNotEmpty) widget.onTyping();
    setState(() {});
  }

  void _enqueue(Json payload, {String? localPath}) {
    ref
        .read(outboxProvider.notifier)
        .add(
          OutboxItem(
            place: widget.place,
            conversationId: widget.placeId,
            createdAt: DateTime.now(),
            localPath: localPath,
            payload: {
              'clientId': newClientId(),
              ...payload,
              if (widget.quoted != null) 'replyTo': widget.quoted!.id,
            },
          ),
        );
    widget.onSent();
  }

  Future<void> _send({bool announcement = false}) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (widget.editing != null) {
      final changed = text != widget.editing!.text;
      if (changed) await attempt(context, () => widget.onEdit(text));
      widget.onCancel();
      return;
    }
    final mentions = widget.place == 'chat'
        ? const <String>[]
        : _mentionsIn(text);
    _enqueue({
      'type': 'text',
      'text': text,
      if (announcement) 'announcement': true,
      if (mentions.isNotEmpty) 'mentions': mentions,
    });
    _input.clear();
    _mentioned.clear();
  }

  Future<void> _later() async {
    final s = context.s;
    final text = _input.text.trim();
    if (text.isEmpty || widget.editing != null) return;
    final pick = await choose<String>(context, [
      (value: 'later', label: s('sendLater'), icon: Icons.schedule_send),
      if (widget.canAnnounce)
        (value: 'announce', label: s('sendAnnouncement'), icon: Icons.campaign),
    ]);
    if (pick == 'announce') return _send(announcement: true);
    if (pick != 'later' || !mounted) return;
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 10))),
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    final ok = await attempt(
      context,
      () => ref.read(apiProvider).post('/scheduled', {
        'place': {'kind': widget.place, 'id': widget.placeId},
        'text': text,
        'sendAt': at.toUtc().toIso8601String(),
      }),
      done: s('scheduled', {'time': '${context.day(at)} ${context.time(at)}'}),
    );
    if (ok) _input.clear();
  }

  Future<void> _attach() async {
    final s = context.s;
    final pick = await choose<String>(context, [
      if (_on('images'))
        (
          value: 'image',
          label: s('photosUpTo3'),
          icon: Icons.photo_library_outlined,
        ),
      if (widget.place == 'chat' && _on('images'))
        (value: 'once', label: s('viewOnce'), icon: Icons.filter_1),
      if (_on('images'))
        (
          value: 'camera',
          label: s('camera'),
          icon: Icons.photo_camera_outlined,
        ),
      if (_on('video'))
        (value: 'video', label: s('video'), icon: Icons.videocam_outlined),
      if (_on('files'))
        (value: 'file', label: s('document'), icon: Icons.attach_file),
      (
        value: 'sticker',
        label: s('stickers'),
        icon: Icons.emoji_emotions_outlined,
      ),
      (value: 'poll', label: s('poll'), icon: Icons.poll_outlined),
      (value: 'contact', label: s('contact'), icon: Icons.person_outline),
      if (widget.giftTo != null || widget.pickGiftTarget != null)
        (value: 'gift', label: s('gift'), icon: Icons.card_giftcard),
    ]);
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'image' || 'once' || 'camera':
        // The app also asks for the camera for video calls, so Android wants the permission here too.
        if (pick == 'camera' &&
            !(await Permission.camera.request()).isGranted) {
          if (mounted) toast(context, context.s('cameraNeeded'));
          return;
        }
        // From the gallery up to three photos at once; they show together as one stack in the chat.
        final files = pick == 'image'
            ? (await ImagePicker().pickMultiImage(
                maxWidth: 2048,
                maxHeight: 2048,
                imageQuality: 85,
                limit: 3,
              )).take(3).toList()
            : [
                await ImagePicker().pickImage(
                  source: pick == 'camera'
                      ? ImageSource.camera
                      : ImageSource.gallery,
                  maxWidth: 2048,
                  maxHeight: 2048,
                  imageQuality: 85,
                ),
              ].whereType<XFile>().toList();
        if (files.isEmpty) return;
        final caption = _input.text.trim();
        for (final (i, file) in files.indexed) {
          _enqueue({
            'type': 'image',
            // The words go with the last photo, under the stack.
            'text': i == files.length - 1 ? caption : '',
            if (pick == 'once') 'viewOnce': true,
          }, localPath: file.path);
        }
        _input.clear();
      case 'video':
        final file = await ImagePicker().pickVideo(
          source: ImageSource.gallery,
          maxDuration: const Duration(minutes: 5),
        );
        if (file != null) {
          _enqueue({'type': 'video', 'text': ''}, localPath: file.path);
        }
      case 'file':
        final picked = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              extensions: [
                'pdf', 'docx', 'xlsx', 'pptx', 'txt', 'zip', //
                'mp3', 'm4a', 'aac', 'ogg', 'wav',
              ],
              uniformTypeIdentifiers: [
                'com.adobe.pdf',
                'org.openxmlformats.wordprocessingml.document',
                'org.openxmlformats.spreadsheetml.sheet',
                'org.openxmlformats.presentationml.presentation',
                'public.plain-text',
                'public.zip-archive',
                'public.audio',
              ],
            ),
          ],
        );
        final path = picked?.path;
        if (path == null) return;
        final audio = fileMime(path)?.startsWith('audio/') ?? false;
        _enqueue({
          'type': audio ? 'audio' : 'document',
          'text': '',
        }, localPath: path);
      case 'sticker':
        await _sticker();
      case 'poll':
        final poll = await showModalBottomSheet<Json>(
          context: context,
          isScrollControlled: true,
          builder: (_) => const PollSheet(),
        );
        if (poll != null) _enqueue({'type': 'poll', 'text': '', 'poll': poll});
      case 'contact':
        final chats = ref.read(chatsProvider).valueOrNull ?? const [];
        final id = await choose<String>(context, [
          for (final c in chats)
            (value: c.peer.id, label: c.peer.displayName, icon: null),
        ], title: s('contact'));
        if (id != null) _enqueue({'type': 'contact', 'contactId': id});
      case 'gift':
        var to = widget.giftTo, name = widget.giftToName;
        if (to == null) {
          final person = await widget.pickGiftTarget!();
          to = person?.id;
          name = person?.displayName;
        }
        if (to != null && mounted) {
          await showGifts(
            context,
            toId: to,
            toName: name ?? '',
            place: widget.place,
            placeId: widget.placeId,
          );
        }
    }
  }

  Future<void> _sticker() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SizedBox(
        height: 360,
        child: Consumer(
          builder: (context, ref, _) => ref
              .watch(stickersProvider)
              .when(
                loading: () => loader,
                error: (e, _) => ErrorState(
                  e,
                  onRetry: () => ref.invalidate(stickersProvider),
                ),
                data: (packs) => ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final p in packs) ...[
                      Text(
                        localName(p, context.s.arabic),
                        style: context.text.titleMedium,
                      ),
                      Wrap(
                        children: [
                          for (final (i, value)
                              in (p['stickers'] as List).indexed)
                            IconButton(
                              iconSize: 44,
                              onPressed: () {
                                Navigator.pop(context);
                                _enqueue({
                                  'type': 'sticker',
                                  'sticker': {'packId': p['id'], 'index': i},
                                  '_sticker': value,
                                });
                              },
                              icon: StickerView(value as String, size: 44),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
        ),
      ),
    ),
  );

  Future<void> _record() async {
    // Asks for the microphone the first time, and only when this button is pressed.
    if (!await _recorder.hasPermission()) {
      if (mounted) toast(context, context.s('micDenied'));
      return;
    }
    final dir = await getTemporaryDirectory();
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: '${dir.path}/voice-${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    if (!mounted) return;
    setState(() => _recordingSince = DateTime.now());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_seconds >= 300) {
        _finish(send: true);
      } else if (mounted) {
        setState(() {});
      }
    });
  }

  int get _seconds => _recordingSince == null
      ? 0
      : DateTime.now().difference(_recordingSince!).inSeconds;

  Future<void> _finish({required bool send}) async {
    _tick?.cancel();
    final long = _seconds >= 1;
    final path = await _recorder.stop();
    if (mounted) setState(() => _recordingSince = null);
    if (path == null) return;
    if (send && long) {
      _enqueue({'type': 'voice', 'text': ''}, localPath: path);
    } else {
      File(path).delete().ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = context.s;
    final editing = widget.editing != null;
    final empty = _input.text.trim().isEmpty;
    if (_recordingSince != null) {
      return Material(
        color: c.panel,
        child: SafeArea(
          top: false,
          child: ListTile(
            leading: IconButton(
              tooltip: s('cancel'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _finish(send: false),
            ),
            title: Text(
              '${s('recording')} ${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, '0')}',
            ),
            trailing: IconButton.filled(
              tooltip: s('send'),
              icon: const Icon(Icons.send),
              onPressed: () => _finish(send: true),
            ),
          ),
        ),
      );
    }
    final ember = c.ember;
    return Material(
      color: ember ? c.canvas : c.panel,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (editing || widget.quoted != null)
              ListTile(
                dense: true,
                leading: Icon(
                  editing ? Icons.edit_outlined : Icons.reply,
                  color: c.accentText,
                ),
                title: Text(
                  widget.quotedText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: s('cancel'),
                  icon: const Icon(Icons.close),
                  onPressed: widget.onCancel,
                ),
              ),
            if (widget.place != 'chat' && !editing)
              MentionSuggestions(
                _input,
                members: '/${widget.place}s/${widget.placeId}/members',
                onPicked: _mention,
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (!editing)
                    ember
                        ? Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: GlassButton(
                              icon: Icons.add_rounded,
                              tooltip: s('attach'),
                              size: 44,
                              onPressed: _attach,
                            ),
                          )
                        : IconButton(
                            tooltip: s('attach'),
                            onPressed: _attach,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                  Expanded(
                    child: ScaledText(
                      factor: ref.watch(textSizesProvider).input,
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        onTap: () {
                          if (_emojis) setState(() => _emojis = false);
                        },
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: s('write'),
                          suffixIcon: IconButton(
                            tooltip: s('emojis'),
                            onPressed: _toggleEmojis,
                            icon: Icon(
                              _emojis
                                  ? Icons.keyboard_outlined
                                  : Icons.emoji_emotions_outlined,
                            ),
                          ),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: ember ? 20 : 16,
                            vertical: ember ? 13 : 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ember ? 28 : 21,
                            ),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              ember ? 28 : 21,
                            ),
                            borderSide: BorderSide(color: c.line),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onLongPress: empty ? null : _later,
                    child: _SendLook(
                      ember: ember,
                      child: IconButton.filled(
                        style: ember
                            ? IconButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                foregroundColor: Colors.white,
                              )
                            : null,
                        tooltip: s(
                          editing
                              ? 'save'
                              : empty
                              ? 'voice'
                              : 'send',
                        ),
                        constraints: BoxConstraints.tightFor(
                          width: ember ? 46 : 42,
                          height: ember ? 46 : 42,
                        ),
                        onPressed: empty && !editing
                            ? (_on('voice')
                                  ? _record
                                  : () => toast(context, s('sendOff')))
                            : _send,
                        icon: Icon(
                          editing
                              ? Icons.check
                              : empty
                              ? Icons.mic
                              : Icons.send,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_emojis) EmojiPanel(onPick: _putEmoji),
          ],
        ),
      ),
    );
  }
}

/// An emoji, or a picture from the pack.
class StickerView extends StatelessWidget {
  const StickerView(this.value, {super.key, this.size = 110});
  final String value;
  final double size;
  @override
  Widget build(BuildContext context) => value.startsWith('https://')
      ? Image.network(value, width: size, height: size, fit: BoxFit.contain)
      : Text(
          value,
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: size * .8, height: 1.2),
        );
}

class PollSheet extends StatefulWidget {
  const PollSheet({super.key});
  @override
  State<PollSheet> createState() => _PollSheetState();
}

class _PollSheetState extends State<PollSheet> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];
  bool _multiple = false;

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  List<String> get _filled => [
    for (final o in _options)
      if (o.text.trim().isNotEmpty) o.text.trim(),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _question,
            maxLength: 300,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: context.s('question')),
          ),
          for (final (i, o) in _options.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: o,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: '${context.s('option')} ${context.number(i + 1)}',
                ),
              ),
            ),
          if (_options.length < 10)
            TextButton(
              onPressed: () =>
                  setState(() => _options.add(TextEditingController())),
              child: Text(context.s('addOption')),
            ),
          SwitchListTile(
            title: Text(context.s('multiple')),
            value: _multiple,
            onChanged: (v) => setState(() => _multiple = v),
          ),
          FilledButton(
            onPressed: _question.text.trim().isEmpty || _filled.length < 2
                ? null
                : () => Navigator.pop(context, <String, dynamic>{
                    'question': _question.text.trim(),
                    'options': _filled,
                    'multiple': _multiple,
                  }),
            child: Text(context.s('done')),
          ),
        ],
      ),
    ),
  );
}

/// Used by messages and posts.
class PollView extends ConsumerStatefulWidget {
  const PollView(this.poll, {super.key, required this.color, this.onVoted});
  final Json poll;
  final Color color;
  final void Function(Json)? onVoted;
  @override
  ConsumerState<PollView> createState() => _PollViewState();
}

class _PollViewState extends ConsumerState<PollView> {
  late Json _poll = widget.poll;

  @override
  void didUpdateWidget(PollView old) {
    super.didUpdateWidget(old);
    _poll = widget.poll;
  }

  Future<void> _vote(String id) async {
    final mine = (_poll['mine'] as List).cast<String>();
    final next = mine.contains(id)
        ? mine.where((x) => x != id).toList()
        : _poll['multiple'] == true
        ? [...mine, id]
        : [id];
    await attempt(context, () async {
      final fresh = asJson(
        await ref.read(apiProvider).put('/polls/${_poll['id']}/vote', {
          'options': next,
        }),
      );
      if (mounted) setState(() => _poll = fresh);
      widget.onVoted?.call(fresh);
    });
  }

  @override
  Widget build(BuildContext context) {
    final voters = _poll['voters'] as int;
    final mine = (_poll['mine'] as List).cast<String>();
    final ends = _poll['closesAt'] as String?;
    final closed =
        ends != null && DateTime.parse(ends).isBefore(DateTime.now());
    final style = context.text.bodyMedium?.copyWith(color: widget.color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _poll['question'] as String,
          style: context.text.titleMedium?.copyWith(color: widget.color),
        ),
        for (final o in mapList(_poll['options'], (j) => j))
          InkWell(
            onTap: closed ? null : () => _vote(o['id'] as String),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        mine.contains(o['id'])
                            ? Icons.check_circle
                            : Icons.circle_outlined,
                        size: 20,
                        color: widget.color,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(o['text'] as String, style: style)),
                      Text(context.number(o['votes'] as int), style: style),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: voters == 0 ? 0 : (o['votes'] as int) / voters,
                  ),
                ],
              ),
            ),
          ),
        Text(
          closed
              ? context.s('pollClosed')
              : context.s('voters', {'n': context.number(voters)}),
          style: context.text.labelSmall?.copyWith(color: widget.color),
        ),
      ],
    );
  }
}

/// The new design's round orange send button; the classic one stays as it was.
class _SendLook extends StatelessWidget {
  const _SendLook({required this.ember, required this.child});
  final bool ember;
  final Widget child;
  @override
  Widget build(BuildContext context) => !ember
      ? child
      : DecoratedBox(
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: SamarColors.flame,
            boxShadow: [BoxShadow(color: Color(0x55FF7B3D), blurRadius: 14)],
          ),
          child: child,
        );
}
