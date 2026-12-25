import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../core/settings.dart';
import '../core/vault.dart';
import '../shared/widgets.dart';
import 'bubble.dart';
import 'chats_screen.dart' show typeLabel;
import 'media_view.dart';

/// Private messages live on the phone, encrypted ones included, so they are searched here.
Future<List<Message>> searchLocal(
  Vault vault,
  String q, {
  String? conversationId,
  Set<String> skip = const {},
}) async {
  final words = q.toLowerCase();
  final chats = conversationId != null
      ? [conversationId]
      : [
          for (final c in await vault.local.chats())
            if (!skip.contains(c)) c,
        ];
  final found = <Message>[];
  for (final c in chats) {
    for (final raw in await vault.local.load(c)) {
      final text = raw['text'];
      if (raw['deleted'] != true &&
          text is String &&
          text.toLowerCase().contains(words)) {
        found.add(Message.fromJson(raw));
      }
    }
  }
  found.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  return found.take(200).toList();
}

class LocalSearchResults extends ConsumerWidget {
  const LocalSearchResults(
    this.q, {
    super.key,
    this.conversationId,
    this.skip = const {},
  });
  final String q;
  final String? conversationId;

  /// Locked chats: not searched.
  final Set<String> skip;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      FutureBuilder<List<Message>>(
        future: searchLocal(
          ref.read(vaultProvider),
          q,
          conversationId: conversationId,
          skip: skip,
        ),
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) return loader;
          if (list.isEmpty) return EmptyState(context.s('noResults'));
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final m = list[i];
              return ListTile(
                title: Text(
                  m.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(context.when(m.createdAt)),
                onTap: conversationId != null
                    ? null
                    : () => context.push('/chats/${m.conversationId}'),
              );
            },
          );
        },
      );
}

/// Photos, sounds and files of a private chat, from the phone.
class LocalMediaList extends ConsumerWidget {
  const LocalMediaList(this.conversationId, this.kind, {super.key});
  final String conversationId, kind;

  bool _fits(Message m) => switch (kind) {
    'visual' => m.type == 'image' || m.type == 'video',
    'audio' => m.type == 'voice' || m.type == 'audio',
    _ => m.type == 'document',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vault = ref.read(vaultProvider);
    return FutureBuilder<List<Message>>(
      future: () async {
        await vault.ready();
        return [
          for (final raw in (await vault.local.load(conversationId)).reversed)
            if (raw['deleted'] != true) Message.fromJson(vault.withFiles(raw)),
        ].where((m) => m.media != null && _fits(m)).toList();
      }(),
      builder: (context, snap) {
        final list = snap.data;
        if (list == null) return loader;
        if (list.isEmpty) return EmptyState(context.s('noResults'));
        return ListView.builder(
          itemCount: list.length,
          itemBuilder: (context, i) {
            final m = list[i];
            final media = m.media!;
            if (kind == 'audio') {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: AudioTile(
                  media.url,
                  color: Theme.of(context).colorScheme.onSurface,
                  seconds: media.duration,
                  voice: m.type == 'voice',
                ),
              );
            }
            return ListTile(
              leading: Icon(
                m.type == 'video'
                    ? Icons.movie
                    : kind == 'visual'
                    ? Icons.image_outlined
                    : Icons.description_outlined,
              ),
              title: Text(
                media.name?.isNotEmpty == true
                    ? media.name!
                    : typeLabel(context, m.type),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(context.when(m.createdAt)),
              onTap: media.url.isEmpty
                  ? null
                  : () => kind == 'visual'
                        ? showMedia(context, media)
                        : openLink(context, media.url),
            );
          },
        );
      },
    );
  }
}
