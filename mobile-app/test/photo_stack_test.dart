import 'package:samar/core/models.dart';
import 'package:samar/features/bubble.dart';
import 'package:flutter_test/flutter_test.dart';

Message _m(
  String id,
  String type,
  int second, {
  String sender = 'a',
  String text = '',
}) => Message(
  id: id,
  conversationId: 'c',
  clientId: id,
  senderId: sender,
  type: type,
  text: text,
  createdAt: DateTime(2026, 12, 25, 20, 0, second),
);

void main() {
  test('three photos sent together make one stack on the newest', () {
    // 0 is the newest, as in the chat list.
    final list = [
      _m('p3', 'image', 30, text: 'shoof'),
      _m('p2', 'image', 20),
      _m('p1', 'image', 10),
      _m('t', 'text', 5),
    ];
    final stacks = photoStacks(list);
    expect(stacks[0]!.map((m) => m.id).join(','), 'p1,p2,p3');
    expect((stacks[1]!).isEmpty, true);
    expect((stacks[2]!).isEmpty, true);
    expect(stacks.containsKey(3), false);
  });

  test(
    'a photo alone, another sender, or one far in time stays on its own',
    () {
      final list = [
        _m('b', 'image', 210, sender: 'b'),
        _m('a2', 'image', 200),
        _m('a1', 'image', 0),
      ];
      final stacks = photoStacks(list);
      expect((stacks).isEmpty, true);
    },
  );

  test('words on an older photo break the stack', () {
    final list = [_m('p2', 'image', 20), _m('p1', 'image', 10, text: 'hi')];
    expect((photoStacks(list)).isEmpty, true);
  });
}
