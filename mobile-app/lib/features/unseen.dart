import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/socket.dart';
import '../shared/widgets.dart';

/// People whose messages I do not see in rooms and groups: blocked, or only hidden. A live message is the same for
/// everyone in the room, so the phone leaves theirs out; history from the server already comes without them.
class Unseen {
  const Unseen({this.blocked = const {}, this.hidden = const {}});
  final Set<String> blocked, hidden;
  bool contains(String id) => blocked.contains(id) || hidden.contains(id);
}

class UnseenController extends Notifier<Unseen> {
  Api get _api => ref.read(apiProvider);

  @override
  Unseen build() {
    if (ref.watch(myIdProvider).isEmpty) return const Unseen();
    listenLive(ref, (_) {}, onReconnect: refresh);
    Future.microtask(refresh);
    return const Unseen();
  }

  Future<void> refresh() async {
    try {
      final j = await _api.get('/social/unseen') as Map;
      state = Unseen(
        blocked: {for (final x in j['blocked'] as List) '$x'},
        hidden: {for (final x in j['hidden'] as List) '$x'},
      );
    } on ApiException {
      // The next connection asks again.
    }
  }

  Future<void> hide(String id, bool on) async {
    on
        ? await _api.put('/social/hidden/$id')
        : await _api.delete('/social/hidden/$id');
    await refresh();
  }

  Future<void> block(String id, bool on) async {
    on
        ? await _api.put('/social/blocks/$id')
        : await _api.delete('/social/blocks/$id');
    await refresh();
  }
}

final unseenProvider = NotifierProvider<UnseenController, Unseen>(
  UnseenController.new,
);

/// Asks, then blocks or unblocks. Returns whether something changed.
Future<bool> toggleBlock(
  BuildContext context,
  WidgetRef ref,
  String id, {
  required bool blocked,
}) async {
  final s = context.s;
  if (!blocked &&
      (!await confirm(context, s('block'), s('blockWarn')) ||
          !context.mounted)) {
    return false;
  }
  return attempt(
    context,
    () => ref.read(unseenProvider.notifier).block(id, !blocked),
    done: s(blocked ? 'unblocked' : 'blockedNow'),
  );
}
