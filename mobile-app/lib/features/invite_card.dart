import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';

/// An invitation into a room or a group, as it arrives in a private chat.
/// The one invited can go in, refuse, or never get invitations from this person again;
/// the one who invited can take it back while it is not answered.
class InviteCard extends ConsumerWidget {
  const InviteCard(this.message, {super.key, required this.mine});
  final Message message;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final invite = asJson(message.raw?['invite']);
    final kind = invite['kind'] as String? ?? 'room';
    final plural = kind == 'group' ? 'groups' : 'rooms';
    final id = invite['id'] as String? ?? '';
    final path = '/$plural/$id';
    final status = invite['status'] as String? ?? 'open';
    final name = invite['name'] as String? ?? '';
    final image = invite['imageUrl'] as String?;
    final api = ref.read(apiProvider);
    final open = status == 'open';
    final colors = context.colors;
    final danger = Theme.of(context).colorScheme.error;

    Future<void> goIn() async {
      // A room with a password opens anyway: its screen asks for the password.
      final ok = await attempt(context, () async {
        try {
          await api.post('$path/join');
        } on ApiException catch (e) {
          if (e.code != 'ROOM_PASSWORD') rethrow;
        }
      });
      if (ok && context.mounted) context.push(path);
    }

    Future<void> refuse() async {
      await attempt(context, () => api.post('$path/leave'));
    }

    Future<void> stopFrom() async {
      final yes = await confirm(
        context,
        s('invite.stop'),
        s('invite.stopBody'),
      );
      if (!yes || !context.mounted) return;
      await attempt(context, () async {
        await api.put('/users/me/invite-blocks/${message.senderId}');
        if (open) await api.post('$path/leave');
      }, done: s('invite.stopped'));
    }

    Future<void> takeBack() async {
      await attempt(
        context,
        () => api.delete('$path/invite/${invite['to']}'),
        done: s('invite.cancelled'),
      );
    }

    final badge = switch (status) {
      'accepted' => (s('invite.accepted'), Icons.check_circle, colors.good),
      'declined' => (s('invite.declined'), Icons.cancel, danger),
      'cancelled' => (s('invite.wasCancelled'), Icons.block, colors.dim),
      _ => null,
    };

    return Container(
      width: 250,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.accent.withAlpha(110)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.mail_outline, size: 18, color: colors.accentText),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s(kind == 'group' ? 'invite.toGroup' : 'invite.toRoom'),
                  style: context.text.labelLarge?.copyWith(
                    color: colors.accentText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Avatar(name: name, url: image, size: 52),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium?.copyWith(color: colors.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (badge != null)
            Row(
              children: [
                Icon(badge.$2, size: 18, color: badge.$3),
                const SizedBox(width: 6),
                Text(
                  badge.$1,
                  style: context.text.labelLarge?.copyWith(color: badge.$3),
                ),
              ],
            ),
          if (!mine && (open || status == 'accepted'))
            FilledButton.icon(
              icon: const Icon(Icons.login),
              label: Text(s(open ? 'invite.join' : 'invite.open')),
              onPressed: open ? goIn : () => context.push(path),
            ),
          if (!mine && open)
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: refuse,
                    child: Text(s('invite.refuse')),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: stopFrom,
                    child: Text(
                      s('invite.stop'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: danger),
                    ),
                  ),
                ),
              ],
            ),
          if (mine && open)
            OutlinedButton.icon(
              icon: const Icon(Icons.undo),
              label: Text(s('invite.takeBack')),
              onPressed: takeBack,
            ),
        ],
      ),
    );
  }
}

/// People whose invitations I never get, with a way to let them invite me again.
class InviteBlocksScreen extends ConsumerStatefulWidget {
  const InviteBlocksScreen({super.key});
  @override
  ConsumerState<InviteBlocksScreen> createState() => _InviteBlocksScreenState();
}

class _InviteBlocksScreenState extends ConsumerState<InviteBlocksScreen> {
  late Future<List<UserCard>> _people = _load();

  Future<List<UserCard>> _load() async => mapList(
    await ref.read(apiProvider).get('/users/me/invite-blocks'),
    UserCard.fromJson,
  );

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('invite.blocks'))),
      body: FutureBuilder<List<UserCard>>(
        future: _people,
        builder: (context, snap) {
          if (snap.hasError)
            return Center(child: Text(errorText(context, snap.error!)));
          final people = snap.data;
          if (people == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (people.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  s('invite.blocksEmpty'),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            children: [
              for (final u in people)
                ListTile(
                  leading: Avatar.of(u),
                  title: Text(u.displayName),
                  trailing: TextButton(
                    child: Text(s('invite.allow')),
                    onPressed: () async {
                      final ok = await attempt(
                        context,
                        () => ref
                            .read(apiProvider)
                            .delete('/users/me/invite-blocks/${u.id}'),
                      );
                      if (ok && mounted) setState(() => _people = _load());
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
