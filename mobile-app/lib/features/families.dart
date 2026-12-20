import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/engine.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';
import 'gifts.dart';

final myFamilyProvider = FutureProvider.autoDispose<Json>((ref) async {
  ref.watch(myIdProvider);
  return asJson(await ref.read(apiProvider).get('/families/mine'));
});
final _familiesProvider = FutureProvider.autoDispose.family<List<Json>, String>(
  (ref, q) async => mapList(
    await ref
        .read(apiProvider)
        .get('/families', query: q.isEmpty ? null : {'q': q}),
    (j) => j,
  ),
);
final _familyProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => asJson(await ref.read(apiProvider).get('/families/$id')),
);

/// The sign of a family is drawn like a badge.
class FamilySign extends StatelessWidget {
  const FamilySign(this.family, {super.key, this.size = 46});
  final Json family;
  final double size;
  @override
  Widget build(BuildContext context) => Jewel({
    'emblem': family['emblem'],
    'colors': family['colors'],
  }, size: size);
}

class FamiliesScreen extends ConsumerStatefulWidget {
  const FamiliesScreen({super.key});
  @override
  ConsumerState<FamiliesScreen> createState() => _FamiliesState();
}

class _FamiliesState extends ConsumerState<FamiliesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final mine = ref.watch(myFamilyProvider).valueOrNull;
    final list = ref.watch(_familiesProvider(_query));
    final family = mine?['family'] == null ? null : asJson(mine!['family']);
    return Scaffold(
      appBar: AppBar(title: Text(s('families'))),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(myFamilyProvider);
          ref.invalidate(_familiesProvider(_query));
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            if (family != null)
              _MyFamily(mine!, family)
            else if (mine != null && mine['enabled'] == true)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Precious(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      Text(
                        s('familyIntro'),
                        textAlign: TextAlign.center,
                        style: context.text.bodyMedium?.copyWith(
                          color: Precious.light,
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => context.push('/new-family'),
                        child: Text(
                          (mine['price'] as int) > 0
                              ? s('createFamilyFor', {
                                  'n': context.number(mine['price'] as int),
                                })
                              : s('createFamily'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              child: TextField(
                decoration: InputDecoration(
                  hintText: s('findFamily'),
                  prefixIcon: const Icon(Icons.search),
                ),
                onSubmitted: (v) => setState(() => _query = v.trim()),
              ),
            ),
            Section(s(_query.isEmpty ? 'familiesWeek' : 'search')),
            ...list.when(
              loading: () => [loader],
              error: (e, _) => [
                ErrorState(
                  e,
                  onRetry: () => ref.invalidate(_familiesProvider(_query)),
                ),
              ],
              data: (rows) => [
                if (rows.isEmpty)
                  EmptyState(s('noFamilies'))
                else
                  Panel(
                    children: [
                      for (final (i, f) in rows.indexed)
                        Appear(
                          index: i,
                          child: ListTile(
                            leading: FamilySign(f),
                            title: Text(
                              '${context.number(i + 1)}. ${f['name']}',
                            ),
                            subtitle: Text(
                              '${s('level', {'n': context.number(f['level'] as int)})}، '
                              '${s('members', {'n': context.number(f['members'] as int)})}',
                            ),
                            trailing: Text(
                              '${context.number(f['week'] as int)} ⭐',
                            ),
                            onTap: () => context.push('/families/${f['id']}'),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MyFamily extends ConsumerWidget {
  const _MyFamily(this.mine, this.family);
  final Json mine, family;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final goal = mine['goal'] as int, week = family['week'] as int;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Precious(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => context.push('/families/${family['id']}'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    FamilySign(family, size: 62),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${family['name']}  [${family['tag']}]',
                            style: context.text.titleLarge?.copyWith(
                              color: Precious.light,
                            ),
                          ),
                          Text(
                            mine['state'] == 'pending'
                                ? s('waitingApproval')
                                : '${s('familyRole.${mine['role']}')}، ${s('myShare', {'n': context.number(mine['week'] as int)})}',
                            style: context.text.bodySmall?.copyWith(
                              color: Precious.light,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (mine['state'] == 'active') ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: (week / goal).clamp(0.0, 1.0),
                      minHeight: 8,
                      color: context.colors.warm,
                      backgroundColor: const Color(0xFF29324D),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s('weekGoal', {
                            'n': context.number(week),
                            'all': context.number(goal),
                          }),
                          style: context.text.labelMedium?.copyWith(
                            color: Precious.light,
                          ),
                        ),
                      ),
                      if (mine['goalReady'] == true)
                        Shine(
                          child: BusyButton(
                            compact: true,
                            label: s('take'),
                            onPressed: () async {
                              await ref
                                  .read(apiProvider)
                                  .post('/families/goal');
                              ref.invalidate(myFamilyProvider);
                              ref.invalidate(walletProvider);
                              if (context.mounted) {
                                playFx(context, 'gold_rain', seconds: 3);
                              }
                            },
                          ),
                        )
                      else if (mine['goalClaimed'] == true)
                        const Icon(Icons.check_circle, color: Color(0xFF7CCBA2))
                      else
                        CoinText(
                          mine['goalCoins'] as int,
                          style: context.text.labelLarge?.copyWith(
                            color: Precious.light,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class FamilyScreen extends ConsumerWidget {
  const FamilyScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final api = ref.read(apiProvider);
    final async = ref.watch(_familyProvider(id));
    final d = async.valueOrNull;
    final mine = ref.watch(myFamilyProvider).valueOrNull;
    final myId = ref.watch(myIdProvider);
    if (d == null) {
      return Scaffold(
        appBar: AppBar(),
        body: async.hasError
            ? ErrorState(
                async.error!,
                onRetry: () => ref.invalidate(_familyProvider(id)),
              )
            : loader,
      );
    }
    final f = asJson(d['family']);
    final here = mine?['family'] != null && asJson(mine!['family'])['id'] == id;
    final role = here ? mine['role'] as String? : null;
    final owner = role == 'owner', lead = owner || role == 'admin';
    void refresh() {
      ref.invalidate(_familyProvider(id));
      ref.invalidate(myFamilyProvider);
    }

    Future<void> act(Future<dynamic> Function() f) async {
      await attempt(context, f);
      refresh();
    }

    Future<void> manage(Json m, UserCard u) async {
      final pick = await choose<String>(context, [
        (value: 'profile', label: s('viewProfile'), icon: Icons.person_outline),
        if (owner && u.id != myId) ...[
          if (m['role'] == 'member')
            (value: 'admin', label: s('makeAdmin'), icon: Icons.star_outline)
          else
            (value: 'member', label: s('makeMember'), icon: Icons.star_border),
          (
            value: 'owner',
            label: s('handOver'),
            icon: Icons.workspace_premium_outlined,
          ),
        ],
        if (lead && u.id != myId && m['role'] != 'owner')
          (
            value: 'remove',
            label: s('removeMember'),
            icon: Icons.person_remove_outlined,
          ),
      ], title: u.displayName);
      if (pick == null || !context.mounted) return;
      if (pick == 'profile') {
        context.push('/users/${u.id}');
        return;
      }
      if (pick != 'admin' &&
          pick != 'member' &&
          !await confirm(
            context,
            s(pick == 'owner' ? 'handOver' : 'removeMember'),
            u.displayName,
          )) {
        return;
      }
      if (!context.mounted) return;
      await act(
        () => pick == 'remove'
            ? api.delete('/families/$id/members/${u.id}')
            : api.put('/families/$id/members/${u.id}/role', {'role': pick}),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(f['name'] as String),
        actions: [
          if (owner)
            IconButton(
              tooltip: s('edit'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => context.push('/new-family', extra: f),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          const SizedBox(height: 8),
          Center(child: FamilySign(f, size: 110)),
          const SizedBox(height: 8),
          Text(
            '[${f['tag']}]',
            textAlign: TextAlign.center,
            style: context.text.titleMedium,
          ),
          Text(
            '${s('level', {'n': context.number(f['level'] as int)})}، '
            '${s('points', {'n': context.number(f['points'] as int)})}، '
            '${context.number(f['members'] as int)} / ${context.number(f['maxMembers'] as int)}',
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
          if ('${f['about']}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('${f['about']}', textAlign: TextAlign.center),
            ),
          const SizedBox(height: 10),
          Center(
            child: here
                ? owner
                      ? TextButton(
                          onPressed: () async {
                            if (await confirm(
                                  context,
                                  s('endFamily'),
                                  s('endFamilyBody'),
                                ) &&
                                context.mounted) {
                              final ok = await attempt(
                                context,
                                () => api.delete('/families/$id', {
                                  'confirm': 'DELETE',
                                }),
                              );
                              ref.invalidate(myFamilyProvider);
                              if (ok && context.mounted) context.pop();
                            }
                          },
                          child: Text(
                            s('endFamily'),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        )
                      : BusyButton(
                          primary: false,
                          label: s(
                            mine['state'] == 'pending'
                                ? 'cancelRequest'
                                : 'leaveFamily',
                          ),
                          onPressed: () async {
                            await api.delete('/families/$id/members/$myId');
                            refresh();
                          },
                        )
                : BusyButton(
                    label: s(f['joinMode'] == 'open' ? 'join' : 'askToJoin'),
                    onPressed: () async {
                      await api.post('/families/$id/join');
                      refresh();
                    },
                  ),
          ),
          if (mapList(d['requests'], (r) => r).isNotEmpty) ...[
            Section(s('requests')),
            Panel(
              children: [
                for (final m in mapList(d['requests'], (m) => m))
                  PersonTile(
                    UserCard.fromJson(asJson(m['user'])),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: s('accept'),
                          icon: Icon(Icons.check, color: context.colors.good),
                          onPressed: () => act(
                            () => api.post(
                              '/families/$id/members/${asJson(m['user'])['id']}/accept',
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: s('decline'),
                          icon: const Icon(Icons.close),
                          onPressed: () => act(
                            () => api.delete(
                              '/families/$id/members/${asJson(m['user'])['id']}',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          Section(s('membersTitle')),
          Panel(
            children: [
              for (final m in mapList(d['members'], (m) => m))
                Builder(
                  builder: (context) {
                    final u = UserCard.fromJson(asJson(m['user']));
                    return PersonTile(
                      u,
                      subtitle: s('familyRole.${m['role']}'),
                      trailing: Text('${context.number(m['week'] as int)} ⭐'),
                      onTap: () => manage(m, u),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

const _metals = ['#E9B949', '#D5DCE8', '#C98B5A', '#F7A8C4', '#9CC7F5'];
const _jewels = [
  '#D8365F',
  '#3B8BE8',
  '#2F8F5B',
  '#7A5BD0',
  '#E8772E',
  '#33457F',
];

class FamilyForm extends ConsumerStatefulWidget {
  const FamilyForm({super.key, this.family});
  final Json? family;
  @override
  ConsumerState<FamilyForm> createState() => _FamilyFormState();
}

class _FamilyFormState extends ConsumerState<FamilyForm> {
  late final _old = widget.family;
  late final _name = TextEditingController(text: _old?['name'] as String?);
  late final _tag = TextEditingController(text: _old?['tag'] as String?);
  late final _about = TextEditingController(text: _old?['about'] as String?);
  late String _emblem = _old?['emblem'] as String? ?? 'lion';
  late final List<String> _colors = _old == null
      ? [_metals.first, _jewels[1]]
      : (_old['colors'] as List).cast<String>().toList();
  late bool _open = _old?['joinMode'] == 'open';
  final _key = newClientId();

  @override
  void dispose() {
    for (final c in [_name, _tag, _about]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final api = ref.read(apiProvider);
    final body = {
      'name': _name.text.trim(),
      'tag': _tag.text.trim(),
      'about': _about.text.trim(),
      'emblem': _emblem,
      'colors': _colors,
      'joinMode': _open ? 'open' : 'approval',
    };
    _old == null
        ? await api.post('/families', {...body, 'idempotencyKey': _key})
        : await api.patch('/families/${_old['id']}', body);
    ref.invalidate(myFamilyProvider);
    ref.invalidate(walletProvider);
    if (_old != null) ref.invalidate(_familyProvider(_old['id'] as String));
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    Widget dots(int at, List<String> all) => Wrap(
      spacing: 10,
      children: [
        for (final (i, c) in all.indexed)
          GestureDetector(
            onTap: () => setState(() => _colors[at] = c),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colorsOf([all[i]]).first,
                border: Border.all(
                  color: _colors[at] == c
                      ? context.colors.ink
                      : context.colors.line,
                  width: _colors[at] == c ? 3 : 1,
                ),
              ),
            ),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(s(_old == null ? 'createFamily' : 'editInfo')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Jewel({'emblem': _emblem, 'colors': _colors}, size: 110),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            maxLength: 30,
            decoration: InputDecoration(labelText: s('familyName')),
          ),
          TextField(
            controller: _tag,
            maxLength: 5,
            decoration: InputDecoration(
              labelText: s('familyTag'),
              helperText: s('familyTagHint'),
            ),
          ),
          TextField(
            controller: _about,
            maxLength: 300,
            maxLines: 3,
            decoration: InputDecoration(labelText: s('description')),
          ),
          Section(s('familySign')),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in emblemNames)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _emblem = e),
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: e == _emblem
                            ? context.colors.accent
                            : context.colors.line,
                        width: e == _emblem ? 2 : 1,
                      ),
                    ),
                    child: Jewel(
                      {'emblem': e, 'colors': _colors},
                      size: 38,
                      moving: e == _emblem,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          dots(0, _metals),
          const SizedBox(height: 10),
          dots(1, _jewels),
          const SizedBox(height: 8),
          SwitchListTile(
            title: Text(s('familyOpen')),
            value: _open,
            onChanged: (v) => setState(() => _open = v),
          ),
          const SizedBox(height: 12),
          BusyButton(
            label: s(_old == null ? 'createFamily' : 'save'),
            onPressed: _save,
          ),
        ],
      ),
    );
  }
}
