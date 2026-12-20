import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';

/// The automatic moderator of a room or a group. Opens for its creator and owners only; the server checks that too.
/// Every change is saved at once.
class GuardScreen extends ConsumerStatefulWidget {
  const GuardScreen(this.path, {super.key});
  final String path;
  @override
  ConsumerState<GuardScreen> createState() => _GuardScreenState();
}

class _GuardScreenState extends ConsumerState<GuardScreen> {
  Json? _g;
  Object? _error;
  Api get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final g = asJson(await _api.get('${widget.path}/guard'));
      if (mounted) setState(() => _g = g);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _set(Json change) async {
    final before = _g;
    setState(() => _g = {...?_g, ...change});
    final ok = await attempt(context, () async {
      final g = asJson(await _api.patch('${widget.path}/guard', change));
      if (mounted) setState(() => _g = g);
    });
    if (!ok && mounted) setState(() => _g = before);
  }

  Future<void> _number(String field, List<int> options, String text) async {
    final pick = await choose<int>(
      context,
      [
        for (final n in options)
          (
            value: n,
            label: context.s(text, {'n': context.number(n)}),
            icon: null,
          ),
      ],
      title: context.s('guard.$field'),
      selected: _g![field] as int,
    );
    if (pick != null) await _set({field: pick});
  }

  Future<void> _addWords() async {
    final text = await askText(
      context,
      context.s('guard.addWords'),
      hint: context.s('guard.addWordsHint'),
      maxLength: 600,
      maxLines: 4,
    );
    if (text == null) return;
    final words = {
      ...(_g!['words'] as List).cast<String>(),
      for (final w in text.split(RegExp(r'[,،\n]')))
        if (w.trim().length >= 2) w.trim(),
    };
    await _set({'words': words.toList()});
  }

  String _minutes(int n) => n == 0
      ? context.s('forever')
      : n % 1440 == 0
      ? context.s('days', {'n': context.number(n ~/ 1440)})
      : n % 60 == 0
      ? context.s('hours', {'n': context.number(n ~/ 60)})
      : context.s('minutes', {'n': context.number(n)});

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final g = _g;
    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s('guard'))),
        body: _error == null
            ? loader
            : ErrorState(
                _error!,
                onRetry: () {
                  setState(() => _error = null);
                  _load();
                },
              ),
      );
    }
    final on = g['enabled'] as bool;
    final action = g['action'] as String;
    Widget toggle(String field) => SwitchListTile(
      title: Text(s('guard.$field')),
      subtitle: Text(s('guard.$field.body')),
      value: g[field] as bool,
      onChanged: (v) => _set({field: v}),
    );
    Widget value(String field, String text, VoidCallback tap) => ListTile(
      title: Text(s('guard.$field')),
      trailing: Text(text, style: context.text.labelLarge),
      onTap: tap,
    );
    return Scaffold(
      appBar: AppBar(title: Text(s('guard'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            child: Precious(
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, size: 34),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      s(on ? 'guardOn' : 'guardOff'),
                      style: context.text.bodyMedium?.copyWith(
                        color: Precious.light,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Panel(children: [toggle('enabled')]),
          if (on) ...[
            Section(s('guard.insults')),
            Panel(
              children: [
                toggle('badWords'),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s('guard.words'), style: context.text.titleMedium),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final w in (g['words'] as List).cast<String>())
                            InputChip(
                              label: Text(w),
                              onDeleted: () => _set({
                                'words': [
                                  for (final x in g['words'] as List)
                                    if (x != w) x,
                                ],
                              }),
                            ),
                          ActionChip(
                            avatar: const Icon(Icons.add, size: 18),
                            label: Text(s('guard.addWords')),
                            onPressed: _addWords,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                value('onWords', s('guard.onWords.${g['onWords']}'), () async {
                  final pick = await choose<String>(
                    context,
                    [
                      for (final x in const ['block', 'mask'])
                        (value: x, label: s('guard.onWords.$x'), icon: null),
                    ],
                    title: s('guard.onWords'),
                    selected: g['onWords'] as String,
                  );
                  if (pick != null) await _set({'onWords': pick});
                }),
              ],
            ),
            Section(s('guard.speed')),
            Panel(
              children: [
                toggle('flood'),
                if (g['flood'] == true) ...[
                  value(
                    'floodMessages',
                    s('guard.messagesN', {
                      'n': context.number(g['floodMessages'] as int),
                    }),
                    () => _number('floodMessages', const [
                      3, 4, 5, 6, 8, 10, 15, 20, //
                    ], 'guard.messagesN'),
                  ),
                  value(
                    'floodSeconds',
                    s('seconds', {
                      'n': context.number(g['floodSeconds'] as int),
                    }),
                    () => _number('floodSeconds', const [
                      5, 8, 10, 15, 20, 30, 60, //
                    ], 'seconds'),
                  ),
                ],
                toggle('repeat'),
                if (g['repeat'] == true)
                  value(
                    'repeatTimes',
                    s('guard.timesN', {
                      'n': context.number(g['repeatTimes'] as int),
                    }),
                    () => _number('repeatTimes', const [
                      2, 3, 4, 5, 8, 10, //
                    ], 'guard.timesN'),
                  ),
              ],
            ),
            Section(s('guard.penalty')),
            Panel(
              children: [
                value(
                  'strikes',
                  s('guard.timesN', {'n': context.number(g['strikes'] as int)}),
                  () => _number('strikes', const [
                    1, 2, 3, 4, 5, 7, 10, //
                  ], 'guard.timesN'),
                ),
                value('action', s('guard.action.$action'), () async {
                  final pick = await choose<String>(
                    context,
                    [
                      (
                        value: 'mute',
                        label: s('guard.action.mute'),
                        icon: Icons.volume_off_outlined,
                      ),
                      (
                        value: 'kick',
                        label: s('guard.action.kick'),
                        icon: Icons.person_remove_outlined,
                      ),
                      (
                        value: 'ban',
                        label: s('guard.action.ban'),
                        icon: Icons.block,
                      ),
                    ],
                    title: s('guard.action'),
                    selected: action,
                  );
                  if (pick != null) await _set({'action': pick});
                }),
                if (action != 'kick')
                  value('minutes', _minutes(g['minutes'] as int), () async {
                    final pick = await choose<int>(
                      context,
                      [
                        for (final n in const [
                          5, 10, 30, 60, 360, 1440, 10080, 43200, 0, //
                        ])
                          (value: n, label: _minutes(n), icon: null),
                      ],
                      title: s('guard.minutes'),
                      selected: g['minutes'] as int,
                    );
                    if (pick != null) await _set({'minutes': pick});
                  }),
                toggle('staffToo'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
