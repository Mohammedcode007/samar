import 'package:flutter_test/flutter_test.dart';
import 'package:samar/core/push.dart';
import 'package:samar/features/spaces_screens.dart';

void main() {
  test('a notification opens our own screens only', () {
    const id = '0123456789abcdef01234567';
    for (final route in [
      '/chats/$id',
      '/rooms/$id/members',
      '/groups/$id',
      '/tweets/$id',
      '/support/$id',
      '/team/support/$id',
      '/wallet',
      '/vip',
    ]) {
      expect(isOwnRoute(route), true, reason: route);
    }
    for (final route in [
      '/security',
      '/rooms/$id/edit',
      'https://evil.test',
      '/chats/1',
      null,
    ]) {
      expect(isOwnRoute(route), false, reason: '$route');
    }
  });

  test('an invitation link says whether it is a room or a group', () {
    const code = 'AbCd_1234-efGH56';
    expect(parseInvite('samar://join/room/$code '), (kind: 'room', code: code));
    expect(parseInvite('samar://join/group/$code')?.kind, 'group');
    expect(parseInvite(code), null);
    expect(parseInvite('samar://join/room/short'), null);
  });
}
