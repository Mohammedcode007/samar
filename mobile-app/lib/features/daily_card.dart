import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/store.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'people.dart';

/// Once a day, at the top of the home screen: a few people you may like to know, picked from real things
/// (friends in common, the same city or country, the same rooms), and one button to say hi to all of them.
final dailyCardProvider = FutureProvider.autoDispose<Json>((ref) async {
  ref.watch(myIdProvider);
  return asJson(await ref.read(apiProvider).get('/social/daily'));
});

/// Why someone is suggested, in a few words.
String reasonText(BuildContext context, Json x) {
  final s = context.s;
  final reasons = (x['reasons'] as List? ?? const []).cast<String>();
  if (reasons.contains('mutual')) {
    return s('mutual', {'n': context.number(x['mutual'] as int? ?? 0)});
  }
  if (reasons.contains('city')) return s('daily.city');
  if (reasons.contains('rooms')) return s('daily.rooms');
  if (reasons.contains('country')) return s('daily.country');
  if (reasons.contains('active')) return s('daily.active');
  return s('daily.new');
}

class DailyPeopleCard extends ConsumerStatefulWidget {
  const DailyPeopleCard({super.key});
  @override
  ConsumerState<DailyPeopleCard> createState() => _DailyPeopleCardState();
}

class _DailyPeopleCardState extends ConsumerState<DailyPeopleCard> {
  final _waved = <String>{};
  bool _all = false;

  String? get _closedDay =>
      ref.read(storeProvider).read<String>('dailyCardClosed');

  void _close(String day) {
    ref.read(storeProvider).write('dailyCardClosed', day);
    setState(() {});
  }

  Future<void> _wave(List<String> ids, {bool all = false}) async {
    final j = asJson(
      await ref.read(apiProvider).post('/social/wave', {
        'userIds': ids,
        'befriend': true,
      }),
    );
    if (!mounted) return;
    setState(() {
      _waved.addAll(ids);
      _all = _all || all;
    });
    toast(
      context,
      context.s('daily.sent', {'n': context.number(j['waved'] as int? ?? 0)}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final card = ref.watch(dailyCardProvider).valueOrNull;
    if (card == null) return const SizedBox.shrink();
    final day = card['day'] as String;
    final people = mapList(card['people'], (x) => x);
    if (people.isEmpty || _closedDay == day) return const SizedBox.shrink();
    final all = _all || card['waved'] == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF7B2FF7), Color(0xFFE0399B), Color(0xFFFF8A3D)],
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFE0399B).withValues(alpha: .35),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 0),
              child: Row(
                children: [
                  const Text('✨', style: TextStyle(fontSize: 20)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s('daily.title'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          s('daily.subtitle'),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: s('close'),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                    ),
                    onPressed: () => _close(day),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 178,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                itemCount: people.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, i) {
                  final x = people[i];
                  final u = UserCard.fromJson(asJson(x['user']));
                  final done = all || _waved.contains(u.id);
                  final reasons = (x['reasons'] as List? ?? const []);
                  // Suggested for the same city or country: that is my country too.
                  final flag =
                      reasons.contains('city') || reasons.contains('country')
                      ? flagOf(ref.read(meProvider)?.country)
                      : '';
                  return Appear(
                    index: i,
                    child: GestureDetector(
                      onTap: () => context.push('/users/${u.id}'),
                      child: Container(
                        width: 118,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .16),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Column(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Avatar.of(u, size: 56),
                                if (flag.isNotEmpty)
                                  PositionedDirectional(
                                    end: -4,
                                    bottom: -2,
                                    child: Text(
                                      flag,
                                      style: const TextStyle(fontSize: 16),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              u.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              reasonText(context, x),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 10.5,
                              ),
                            ),
                            const Spacer(),
                            SizedBox(
                              height: 30,
                              width: double.infinity,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: done
                                      ? Colors.white24
                                      : Colors.white,
                                  foregroundColor: const Color(0xFFB0247A),
                                  padding: EdgeInsets.zero,
                                ),
                                onPressed: done
                                    ? null
                                    : () =>
                                          attempt(context, () => _wave([u.id])),
                                child: Text(
                                  done
                                      ? '✓ ${s('daily.waved')}'
                                      : '👋 ${s('daily.hi')}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: done ? Colors.white : null,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF7B2FF7),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  onPressed: all
                      ? null
                      : () => attempt(
                          context,
                          () => _wave([
                            for (final x in people)
                              if (!_waved.contains(asJson(x['user'])['id']))
                                asJson(x['user'])['id'] as String,
                          ], all: true),
                        ),
                  icon: const Text('👋', style: TextStyle(fontSize: 18)),
                  label: Text(
                    s(all ? 'daily.allDone' : 'daily.all'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
