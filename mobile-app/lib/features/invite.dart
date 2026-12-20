import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/paged.dart';
import '../shared/widgets.dart';
import 'bubble.dart';

final inviteProvider = FutureProvider.autoDispose<Json>(
  (ref) async => asJson(await ref.read(apiProvider).get('/invite')),
);

/// My own download link: whoever installs the app from it brings coins.
class InviteScreen extends ConsumerWidget {
  const InviteScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final async = ref.watch(inviteProvider);
    final d = async.valueOrNull;
    if (d == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s('invite'))),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(inviteProvider),
              )
            : loader,
      );
    }
    final url = d['url'] as String;
    final words = '${localName(d, s.arabic, 'share')}\n$url';
    Future<void> copy(String text) async {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) toast(context, s('copied'));
    }

    Widget step(String icon, String text, int coins) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(icon, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
          if (coins > 0) CoinText(coins),
        ],
      ),
    );
    Widget count(String label, int n) => Expanded(
      child: Column(
        children: [
          Text(context.number(n), style: context.text.titleLarge),
          Text(s(label), style: context.text.labelSmall),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(s('invite'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Precious(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  const Text('💌', style: TextStyle(fontSize: 42)),
                  Text(
                    s('inviteTitle'),
                    textAlign: TextAlign.center,
                    style: context.text.titleLarge?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SelectableText(
                    url,
                    textAlign: TextAlign.center,
                    textDirection: TextDirection.ltr,
                    style: context.text.bodyMedium?.copyWith(
                      color: Precious.light,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        icon: const Icon(Icons.copy, size: 18),
                        label: Text(s('copyLink')),
                        onPressed: () => copy(words),
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.send, size: 18),
                        label: const Text('WhatsApp'),
                        onPressed: () => openLink(
                          context,
                          'https://wa.me/?text=${Uri.encodeComponent(words)}',
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => copy(d['code'] as String),
                    child: Text('${s('inviteCode')}: ${d['code']}'),
                  ),
                ],
              ),
            ),
          ),
          if (d['enabled'] != true)
            EmptyState(s('inviteOff'))
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                children: [
                  step('📲', s('inviteStep1'), d['coinsOnSignup'] as int),
                  step(
                    '🔥',
                    s('inviteStep2', {
                      'days': context.number(d['activeDays'] as int),
                      'n': context.number(d['activeMessages'] as int),
                    }),
                    d['coinsWhenActive'] as int,
                  ),
                  step('🎁', s('inviteStep3'), d['coinsForFriend'] as int),
                ],
              ),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              count('visits', d['visits'] as int),
              count('joinedFriends', d['joined'] as int),
              count('activeFriends', d['active'] as int),
              count('earnedCoins', d['earned'] as int),
            ],
          ),
          Section(s('friendsFromLink')),
          SizedBox(
            height: 320,
            child: PagedList<Json>(
              path: '/invite/friends',
              parse: (j) => j,
              empty: s('noInvited'),
              builder: (context, r, _) => r['user'] == null
                  ? const SizedBox.shrink()
                  : PersonTile(
                      UserCard.fromJson(asJson(r['user'])),
                      subtitle: s('invite.${r['status']}'),
                      trailing: CoinText(r['coins'] as int),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
