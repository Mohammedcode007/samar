import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'people.dart';

final helpProvider = FutureProvider.autoDispose<Json>(
  (ref) async => asJson(await ref.read(apiProvider).get('/help')),
);

/// Everything that the customer service account explains when someone writes "help" to it.
class HelpScreen extends ConsumerWidget {
  const HelpScreen({super.key, this.section});
  final String? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    return Scaffold(
      appBar: AppBar(title: Text(s('help'))),
      body: ref
          .watch(helpProvider)
          .when(
            loading: () => loader,
            error: (e, _) =>
                ErrorState(e, onRetry: () => ref.invalidate(helpProvider)),
            data: (d) {
              final topics = mapList(d['topics'], (t) => t);
              final account = d['account'] == null
                  ? null
                  : UserCard.fromJson(asJson(d['account']));
              final order = section == 'games'
                  ? const ['games', 'app']
                  : const ['app', 'games'];
              return ListView(
                padding: const EdgeInsets.only(bottom: 28),
                children: [
                  if (account != null)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Precious(
                        child: Row(
                          children: [
                            Avatar.of(account, size: 48),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                s('helpAccount'),
                                style: context.text.bodyMedium?.copyWith(
                                  color: Precious.light,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            BusyButton(
                              compact: true,
                              label: s('writeHelp'),
                              onPressed: () =>
                                  openChatWith(context, ref, account.id),
                            ),
                          ],
                        ),
                      ),
                    ),
                  for (final part in order) ...[
                    Section(s('help.$part')),
                    Panel(
                      children: [
                        for (final (i, t)
                            in topics
                                .where((t) => t['section'] == part)
                                .indexed)
                          Appear(
                            index: i,
                            child: ExpansionTile(
                              leading: Text(
                                '${t['icon'] ?? '☾'}',
                                style: const TextStyle(fontSize: 22),
                              ),
                              title: Text(localName(t, s.arabic)),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    0,
                                    18,
                                    16,
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Text(localName(t, s.arabic, 'text')),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
    );
  }
}
