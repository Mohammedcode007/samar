import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/message_log.dart';
import 'package:samar/core/models.dart';

Message msg(int seq, {String? id, String text = 'x', DateTime? expiresAt}) =>
    Message(
      id: id ?? 'id$seq',
      conversationId: 'c',
      clientId: 'client$seq',
      senderId: 'a',
      type: 'text',
      seq: seq,
      text: text,
      createdAt: DateTime(2026, 1, 1, 0, seq),
      expiresAt: expiresAt,
    );

void main() {
  List<int> seqs(MessageLog l) => [for (final m in l.messages) m.seq];

  test('keeps one copy of each message, newest first, whatever order they arrive in', () {
    final log = const MessageLog.empty()
        .merge([msg(3), msg(1)])
        .merge([msg(2)])
        .merge([msg(3), msg(4)]);
    expect(seqs(log), [4, 3, 2, 1]);
    expect(log.lastSeq, 4);
    expect(log.firstSeq, 1);
  });

  test(
    'an update replaces a loaded message and ignores one that is not loaded',
    () {
      final log = const MessageLog.empty().merge([msg(5)]);
      expect(log.update(msg(5, text: 'new')).messages.single.text, 'new');
      expect(seqs(log.update(msg(1))), [5]);
    },
  );

  test('remembers whether older messages exist', () {
    final log = const MessageLog.empty().merge([msg(1)], hasOlder: false);
    expect(log.hasOlder, false);
    expect(log.merge([msg(2)]).hasOlder, false);
  });

  test('removes expired messages only', () {
    final now = DateTime(2026, 6);
    final log = const MessageLog.empty().merge([
      msg(1, expiresAt: now),
      msg(2, expiresAt: now.add(const Duration(seconds: 1))),
      msg(3),
    ]);
    expect(seqs(log.withoutExpired(now)), [3, 2]);
  });

  test('an outbox item survives being saved and read again', () {
    final item = OutboxItem(
      conversationId: 'c',
      payload: {'clientId': 'abc12345', 'type': 'text', 'text': 'أهلًا'},
      createdAt: DateTime(2026, 1, 1),
    );
    final back = OutboxItem.fromJson(item.toJson());
    expect(back.clientId, 'abc12345');
    expect(back.toMessage('me', null).state, SendState.sending);
    final failed = back.copyWith(failed: () => 'no');
    expect(failed.toMessage('me', null).state, SendState.failed);
    expect(failed.copyWith(failed: () => null).failed, null);
  });

  test('retries network trouble and busy servers, not refusals', () {
    expect([null, 429, 500, 503].every(isTemporary), true);
    expect([400, 403, 404, 422].any(isTemporary), false);
    expect([0, 1, 4, 9].map((a) => backoff(a).inSeconds).toList(), [
      1,
      2,
      16,
      30,
    ]);
  });

  test('pinned chats come first, then the newest', () {
    Conversation chat(String id, int day, {bool pinned = false}) =>
        Conversation(
          id: id,
          pinned: pinned,
          lastMessageAt: DateTime(2026, 1, day),
          peer: const UserCard(
            id: 'p',
            publicId: '1',
            username: 'u',
            displayName: 'n',
          ),
        );
    final list = [chat('old', 1), chat('new', 3), chat('pin', 2, pinned: true)]
      ..sort(compareConversations);
    expect(list.map((c) => c.id).toList(), ['pin', 'new', 'old']);
  });
}
