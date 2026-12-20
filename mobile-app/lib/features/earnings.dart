import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'gifts.dart';

final _earningsProvider = FutureProvider.autoDispose<Json>(
  (ref) async => asJson(await ref.read(apiProvider).get('/earnings')),
);

/// What gifts in my rooms earned me.
class EarningsScreen extends ConsumerWidget {
  const EarningsScreen({super.key});

  Future<int?> _amount(BuildContext context, Json d) async {
    final text = await askText(
      context,
      context.s('howManyCoins'),
      hint: context.number(d['balance'] as int),
      maxLength: 9,
    );
    final n = int.tryParse(text ?? '');
    return n == null || n < 1 ? null : n;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final async = ref.watch(_earningsProvider);
    final d = async.valueOrNull;
    if (d == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s('earnings'))),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(_earningsProvider),
              )
            : loader,
      );
    }
    final balance = d['balance'] as int;
    final rate = d['coinsPerUnit'] as int;
    String money(int minor) =>
        '${context.number(minor ~/ 100)} ${d['currency']}';
    return Scaffold(
      appBar: AppBar(title: Text(s('earnings'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Precious(
              metal: true,
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(s('earningsBalance')),
                  Text(
                    context.number(balance),
                    style: context.text.displayLarge?.copyWith(
                      color: Precious.ink,
                    ),
                  ),
                  Text(
                    s('earningsHow', {
                      'n': context.number(d['percent'] as int),
                    }),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
          if (d['enabled'] != true) EmptyState(s('earningsOff')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                BusyButton(
                  label: s('toCoins'),
                  onPressed: balance < 1
                      ? null
                      : () async {
                          final n = await _amount(context, d);
                          if (n == null) return;
                          await api.post('/earnings/to-coins', {
                            'coins': n,
                            'idempotencyKey': newClientId(),
                          });
                          ref.invalidate(_earningsProvider);
                          ref.invalidate(walletProvider);
                        },
                ),
                if (d['cashOut'] == true)
                  BusyButton(
                    primary: false,
                    label: s('askPayout'),
                    onPressed: balance < (d['minCoins'] as int)
                        ? null
                        : () async {
                            final n = await _amount(context, d);
                            if (n == null || !context.mounted) return;
                            final method = await askText(
                              context,
                              s('payoutMethod'),
                              hint: s('payoutMethodHint'),
                              maxLength: 40,
                            );
                            if (method == null || !context.mounted) return;
                            final where = await askText(
                              context,
                              s('payoutWhere'),
                              maxLength: 200,
                            );
                            if (where == null || !context.mounted) return;
                            if (!await confirm(
                              context,
                              s('askPayout'),
                              s('payoutSure', {
                                'n': context.number(n),
                                'money': money(n * 100 ~/ rate),
                              }),
                            )) {
                              return;
                            }
                            await api.post('/earnings/payout', {
                              'coins': n,
                              'method': method,
                              'details': where,
                              'idempotencyKey': newClientId(),
                            });
                            ref.invalidate(_earningsProvider);
                          },
                  ),
              ],
            ),
          ),
          if (d['cashOut'] == true)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                s('payoutRules', {
                  'min': context.number(d['minCoins'] as int),
                  'rate': context.number(rate),
                  'currency': '${d['currency']}',
                }),
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
            ),
          if (mapList(d['payouts'], (p) => p).isNotEmpty) ...[
            Section(s('payouts')),
            Panel(
              children: [
                for (final p in mapList(d['payouts'], (p) => p))
                  ListTile(
                    title: Text(money(p['amountMinor'] as int)),
                    subtitle: Text(
                      [
                        s('payout.${p['status']}'),
                        if ('${p['note']}'.isNotEmpty) p['note'],
                      ].join('، '),
                    ),
                    trailing: CoinText(p['coins'] as int),
                  ),
              ],
            ),
          ],
          Section(s('history')),
          if (mapList(d['entries'], (e) => e).isEmpty)
            EmptyState(s('noEarnings'))
          else
            Panel(
              children: [
                for (final e in mapList(d['entries'], (e) => e))
                  ListTile(
                    title: Text(s('earning.${e['type']}')),
                    subtitle: Text(
                      context.when(
                        DateTime.parse(e['createdAt'] as String).toLocal(),
                      ),
                    ),
                    trailing: Text(
                      context.number(e['amount'] as int),
                      style: context.text.labelLarge?.copyWith(
                        color: (e['amount'] as int) > 0
                            ? context.colors.good
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
