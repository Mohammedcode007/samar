import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Private messages kept on this phone, one file per chat, opened (decrypted) already.
///
/// The server keeps a private message for a limited time only; this is where it stays after that.
/// Each file is a list of JSON lines: a message (the newest line for an id wins), or
/// `{"_gone": [ids]}`. A file is rewritten when it holds far more lines than messages.
class LocalChats {
  LocalChats(this.account);
  final String account;
  Directory? _dir;
  final _chains = <String, Future<void>>{};

  Future<Directory> dir() async {
    final made = _dir;
    if (made != null) return made;
    final base = await getApplicationSupportDirectory();
    return _dir = await Directory('${base.path}/chats/$account')
        .create(recursive: true);
  }

  Future<File> _file(String chat) async =>
      File('${(await dir()).path}/$chat.jsonl');

  /// One write at a time per file, in order.
  Future<void> _serial(String chat, Future<void> Function() step) {
    final next = (_chains[chat] ?? Future.value()).then((_) => step());
    _chains[chat] = next.catchError((_) {});
    return next;
  }

  /// All messages of a chat, oldest first.
  Future<List<Json>> load(String chat) async {
    final rows = <String, Json>{};
    var lines = 0;
    await _serial(chat, () async {
      final file = await _file(chat);
      if (!await file.exists()) return;
      for (final line in const LineSplitter().convert(
        await file.readAsString(),
      )) {
        if (line.isEmpty) continue;
        lines++;
        try {
          final j = asJson(jsonDecode(line));
          final gone = j['_gone'];
          if (gone is List) {
            for (final id in gone) {
              rows.remove(id);
            }
          } else if (j['id'] is String) {
            rows[j['id'] as String] = j;
          }
        } on FormatException {
          // A line cut short when the phone switched off; the rest is fine.
        }
      }
    });
    final list = rows.values.toList()
      ..sort(
        (a, b) => (a['seq'] as int? ?? 0).compareTo(b['seq'] as int? ?? 0),
      );
    if (lines > list.length * 2 + 200) await _rewrite(chat, list);
    return list;
  }

  Future<void> _rewrite(String chat, List<Json> list) =>
      _serial(chat, () async {
        final file = await _file(chat);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(
          list.map((j) => '${jsonEncode(j)}\n').join(),
          flush: true,
        );
        await tmp.rename(file.path);
      });

  Future<void> put(String chat, Iterable<Json> messages) {
    final lines = [
      for (final m in messages)
        if (m['id'] is String && !(m['id'] as String).startsWith('local:'))
          '${jsonEncode(m)}\n',
    ];
    if (lines.isEmpty) return Future.value();
    return _serial(chat, () async {
      await (await _file(chat))
          .writeAsString(lines.join(), mode: FileMode.append, flush: true);
    });
  }

  Future<void> drop(String chat, Iterable<String> ids) {
    final list = ids.toList();
    if (list.isEmpty) return Future.value();
    return _serial(chat, () async {
      await (await _file(chat)).writeAsString(
        '${jsonEncode({'_gone': list})}\n',
        mode: FileMode.append,
        flush: true,
      );
    });
  }

  Future<void> clear(String chat) => _serial(chat, () async {
    final file = await _file(chat);
    if (await file.exists()) await file.delete();
  });

  Future<List<String>> chats() async => [
    await for (final f in (await dir()).list())
      if (f is File && f.path.endsWith('.jsonl'))
        f.uri.pathSegments.last.replaceAll('.jsonl', ''),
  ];

  /// Everything, for a backup: chat id → messages.
  Future<Map<String, List<Json>>> exportAll() async => {
    for (final c in await chats()) c: await load(c),
  };

  /// From a backup: what is here already stays, the backup fills the rest.
  Future<void> importAll(Map<String, dynamic> all) async {
    for (final e in all.entries) {
      final have = {for (final m in await load(e.key)) m['id']};
      await put(e.key, [
        for (final m in (e.value as List).map(asJson))
          if (!have.contains(m['id'])) m,
      ]);
    }
  }
}
