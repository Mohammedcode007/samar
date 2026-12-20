import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:samar/core/models.dart';
import 'package:samar/core/session.dart';
import 'package:samar/core/theme.dart';
import 'package:samar/features/bubble.dart';

const peer = UserCard(
  id: 'b',
  publicId: '123456789',
  username: 'mona',
  displayName: 'منى',
);

Conversation chat({int? read, int delivered = 0}) => Conversation(
  id: 'c',
  peer: peer,
  lastMessageAt: DateTime(2026),
  peerReadSeq: read,
  peerDeliveredSeq: delivered,
);

Message message({String text = 'أهلًا', bool deleted = false}) => Message(
  id: 'm',
  conversationId: 'c',
  clientId: 'x',
  senderId: 'a',
  type: 'text',
  seq: 1,
  text: text,
  deleted: deleted,
  createdAt: DateTime(2026),
);

Future<void> show(
  WidgetTester tester,
  Widget child, {
  String lang = 'ar',
}) async {
  await initializeDateFormatting();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        myIdProvider.overrideWithValue('a'),
        meProvider.overrideWithValue(null),
        meLookProvider.overrideWithValue(const Look()),
      ],
      child: MaterialApp(
        locale: Locale(lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: samarTheme(Brightness.dark),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'my messages sit on the left in Arabic and on the right in English',
    (tester) async {
      final bubble = MessageBubble(
        message: message(),
        chat: chat(),
        mine: true,
      );
      await show(tester, bubble);
      expect(tester.getCenter(find.text('أهلًا')).dx, lessThan(400));
      await show(tester, bubble, lang: 'en');
      expect(tester.getCenter(find.text('أهلًا')).dx, greaterThan(400));
    },
  );

  testWidgets('English text keeps its direction inside the Arabic app', (
    tester,
  ) async {
    await show(
      tester,
      MessageBubble(
        message: message(text: 'Hello!'),
        chat: chat(),
        mine: true,
      ),
    );
    expect(
      tester.widget<Text>(find.text('Hello!')).textDirection,
      TextDirection.ltr,
    );
  });

  testWidgets('ticks go from sent to delivered to read', (tester) async {
    Widget at({int? read, int delivered = 0}) => MessageBubble(
      message: message(),
      chat: chat(read: read, delivered: delivered),
      mine: true,
    );
    await show(tester, at());
    expect(find.bySemanticsLabel(RegExp('أُرسلت')), findsWidgets);
    await show(tester, at(delivered: 1));
    expect(find.bySemanticsLabel(RegExp('وصلت')), findsWidgets);
    await show(tester, at(read: 1, delivered: 1));
    expect(find.bySemanticsLabel(RegExp('قُرئت')), findsWidgets);
  });

  testWidgets('a deleted message never shows its text', (tester) async {
    await show(
      tester,
      MessageBubble(
        message: message(text: 'سر', deleted: true),
        chat: chat(),
        mine: false,
      ),
    );
    expect(find.text('سر'), findsNothing);
    expect(find.text('تم حذف هذه الرسالة'), findsOneWidget);
  });
}
