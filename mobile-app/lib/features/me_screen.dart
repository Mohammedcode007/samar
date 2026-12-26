import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api.dart';
import '../core/background.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/sounds.dart';
import '../shared/widgets.dart';
import 'bubble.dart' show openLink;
import 'growth.dart';
import 'leaving.dart';
import 'luxury.dart';
import 'more.dart';
import 'lively_room.dart';
import 'people.dart';
import 'team.dart';

class MeScreen extends ConsumerWidget {
  const MeScreen({super.key});

  Future<void> _logout(BuildContext context, WidgetRef ref, Me me) async {
    // Only an account from before passwords gets here: signing out now would lose it.
    if (!me.hasPassword) {
      toast(context, context.s('setPasswordFirst'));
      context.push('/password');
      return;
    }
    await signOut(context, ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final me = ref.watch(meProvider);
    if (me == null) return const SizedBox.shrink();
    final stats = ref.watch(profileProvider(me.id)).valueOrNull?.stats;
    final lang = ref.watch(localeProvider).languageCode;
    final theme = ref.watch(themeProvider);
    final team = ref.watch(teamProvider).valueOrNull;
    final on =
        ref.watch(featuresProvider).valueOrNull ?? const <String, dynamic>{};
    Widget link(IconData icon, String label, String route) => ListTile(
      leading: Icon(icon),
      title: Text(s(label)),
      trailing: Icon(Icons.chevron_right, size: 18, color: context.colors.dim),
      onTap: () => context.push(route),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(s('me')),
        actions: [
          IconButton(
            tooltip: s('editProfile'),
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => context.push('/edit-profile'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(profileProvider(me.id)),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            ProfileHeader(
              name: me.displayName,
              username: me.username,
              publicId: me.publicId,
              avatarUrl: me.avatarUrl,
              coverUrl: me.coverUrl,
              verified: me.verified,
              bio: me.bio,
              place: placeText(context, me.city, me.country),
              country: me.country,
              stats: stats,
              look: ref.watch(meLookProvider),
              onStat: (k) => context.push('/users/${me.id}/$k'),
            ),
            if (team != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                child: Precious(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    textColor: Precious.light,
                    iconColor: Precious.light,
                    leading: const Icon(Icons.verified_user_outlined),
                    title: Text(s('team')),
                    subtitle: Text(s('team.${team['role']}')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/team'),
                  ),
                ),
              ),
            if (me.limits.isNotEmpty)
              Panel(
                children: [
                  ListTile(
                    leading: Icon(
                      Icons.gpp_maybe_outlined,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(s('limited.title')),
                    subtitle: Text(
                      [
                        for (final l in me.limits)
                          [
                            s('feature.${l['feature']}'),
                            if (l['until'] != null)
                              s('untilTime', {
                                'time': context.when(
                                  DateTime.parse(l['until'] as String)
                                      .toLocal(),
                                ),
                              }),
                          ].join(' '),
                        if ('${me.limits.first['reason']}'.isNotEmpty)
                          '${s('reason')}: ${me.limits.first['reason']}',
                      ].join('\n'),
                    ),
                    onTap: () => context.push('/support'),
                  ),
                ],
              ),
            const LevelCard(),
            const DailyGift(),
            ProfileMore(
              UserCard.fromJson({
                ...me.json,
                'look': ref.watch(meLookProvider).json,
              }),
              mine: true,
            ),
            Panel(
              children: [
                if (on['invite'] != false)
                  link(Icons.mail_outline, 'invite', '/invite'),
                if (on['families'] != false)
                  link(Icons.shield_moon_outlined, 'families', '/families'),
                if (on['bonds'] != false)
                  link(Icons.favorite_border, 'bonds', '/bonds'),
                if (on['games'] != false)
                  link(
                    Icons.sports_esports_outlined,
                    'bestPlayers',
                    '/game-leaders',
                  ),
                if (on['match'] == true)
                  link(
                    Icons.record_voice_over_outlined,
                    'voiceMatch',
                    '/match',
                  ),
                if (on['earnings'] == true)
                  link(Icons.savings_outlined, 'earnings', '/earnings'),
              ],
            ),
            Panel(
              children: [
                link(Icons.monetization_on_outlined, 'wallet', '/wallet'),
                link(Icons.workspace_premium_outlined, 'vip', '/vip'),
                link(Icons.inventory_2_outlined, 'inventory', '/inventory'),
                link(Icons.style_outlined, 'game.arena', '/arena'),
                link(Icons.campaign_outlined, 'entryMessage', '/entry-message'),
                link(Icons.leaderboard_outlined, 'leaderboard', '/leaderboard'),
              ],
            ),
            Panel(
              children: [
                link(Icons.people_outline, 'people', '/people'),
                link(Icons.visibility_outlined, 'visitors', '/visitors'),
                link(Icons.history, 'storyArchive', '/story-archive'),
                link(Icons.star_border, 'closeFriends', '/close-friends'),
                link(Icons.schedule_send, 'scheduledMessages', '/scheduled'),
              ],
            ),
            Panel(
              children: [
                link(Icons.help_outline, 'help', '/help'),
                link(Icons.support_agent, 'support', '/support'),
              ],
            ),
            Panel(
              children: [
                link(Icons.shield_outlined, 'security', '/security'),
                link(Icons.enhanced_encryption_outlined, 'e2eTitle', '/e2e'),
                link(Icons.lock_outline, 'privacy', '/privacy'),
                link(
                  Icons.notifications_outlined,
                  'notifications',
                  '/notification-settings',
                ),
                link(Icons.block, 'blocked', '/blocked'),
                link(
                  Icons.visibility_off_outlined,
                  'hiddenPeople',
                  '/hidden-people',
                ),
                if (Background.supported)
                  ListTile(
                    leading: const Icon(Icons.bolt_outlined),
                    title: Text(s('workBehind')),
                    subtitle: Text(s('workBehindBody')),
                    onTap: () => chooseLeaving(context, ref),
                  ),
                link(Icons.format_size, 'textSize', '/settings/text-size'),
                link(Icons.translate, 'translation', '/settings/translate'),
                link(
                  Icons.verified_outlined,
                  'nameMark',
                  '/settings/name-mark',
                ),
                ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(s('language')),
                  trailing: Text(lang == 'ar' ? 'العربية' : 'English'),
                  onTap: () async {
                    final pick = await choose<String>(context, [
                      (value: 'ar', label: 'العربية', icon: null),
                      (value: 'en', label: 'English', icon: null),
                    ], selected: lang);
                    if (pick != null) {
                      ref.read(localeProvider.notifier).set(pick);
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: Text(s('design')),
                  subtitle: Text(s('designNote')),
                  trailing: Text(s('design.${ref.watch(designProvider)}')),
                  onTap: () async {
                    final pick = await choose<String>(context, [
                      for (final d in DesignController.choices)
                        (value: d, label: s('design.$d'), icon: null),
                    ], selected: ref.read(designProvider));
                    if (pick != null) {
                      ref.read(designProvider.notifier).set(pick);
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.celebration_outlined),
                  title: Text(s('lively.style')),
                  subtitle: Text(
                    s(
                      ref.watch(roomStyleProvider) == 'lively'
                          ? 'lively.styleLively'
                          : 'lively.styleClassic',
                    ),
                  ),
                  onTap: () async {
                    final pick = await choose<String>(context, [
                      (
                        value: 'lively',
                        label: s('lively.styleLively'),
                        icon: Icons.auto_awesome,
                      ),
                      (
                        value: 'classic',
                        label: s('lively.styleClassic'),
                        icon: Icons.view_agenda_outlined,
                      ),
                    ], selected: ref.read(roomStyleProvider));
                    if (pick != null)
                      ref.read(roomStyleProvider.notifier).set(pick);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.dark_mode_outlined),
                  title: Text(s('theme')),
                  trailing: Text(s(theme.name)),
                  onTap: () async {
                    final pick = await choose<ThemeMode>(context, [
                      for (final m in ThemeMode.values)
                        (value: m, label: s(m.name), icon: null),
                    ], selected: theme);
                    if (pick != null) {
                      ref.read(themeProvider.notifier).set(pick);
                    }
                  },
                ),
              ],
            ),
            // The policy pages of the website, as Google Play asks the app to show them too.
            Panel(
              children: [
                for (final (icon, label, page) in const [
                  (Icons.privacy_tip_outlined, 'privacyPolicy', 'privacy'),
                  (Icons.gavel_outlined, 'termsOfUse', 'terms'),
                  (Icons.child_care_outlined, 'childSafety', 'child-safety'),
                ])
                  ListTile(
                    leading: Icon(icon),
                    title: Text(s(label)),
                    trailing: Icon(
                      Icons.open_in_new,
                      size: 18,
                      color: context.colors.dim,
                    ),
                    onTap: () => openLink(
                      context,
                      '$apiUrl/site/$page${s.arabic ? '' : '?lang=en'}',
                    ),
                  ),
              ],
            ),
            Panel(
              children: [
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: Text(s('logout')),
                  onTap: () => _logout(context, ref, me),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late final Me _me = ref.read(meProvider)!;
  late final _name = TextEditingController(text: _me.displayName);
  late final _bio = TextEditingController(text: _me.bio);
  late final _city = TextEditingController(text: _me.city ?? '');
  late String? _country = _me.country;
  double? _upload;

  @override
  void dispose() {
    for (final c in [_name, _bio, _city]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _photo(String kind, {bool moving = false}) async {
    final cover = kind == 'cover';
    // Resizing would keep only the first frame, so a GIF goes as it is.
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: moving ? null : (cover ? 1600 : 800),
      maxHeight: moving ? null : (cover ? 1600 : 800),
      imageQuality: moving ? null : 88,
    );
    if (file == null || !mounted) return;
    if (moving && imageMime(file.path) != 'image/gif') {
      return toast(context, context.s('notGif'));
    }
    setState(() => _upload = 0);
    await attempt(context, () async {
      final api = ref.read(apiProvider);
      final id = await api.upload(
        File(file.path),
        purpose: kind,
        mime: imageMime(file.path),
        onProgress: (p) {
          if (mounted) setState(() => _upload = p);
        },
      );
      ref
          .read(sessionProvider.notifier)
          .update(await api.put('/users/me/$kind', {'mediaId': id}));
    });
    if (mounted) setState(() => _upload = null);
  }

  Future<void> _save() async {
    final api = ref.read(apiProvider);
    final session = ref.read(sessionProvider.notifier);
    // The shown name changes a few times a month, for coins: say so and ask first.
    if (_name.text.trim() != ref.read(meProvider)!.displayName) {
      final rule = asJson(await api.get('/users/me/rename'));
      if (!mounted) return;
      final s = context.s;
      if ((rule['left'] as int) <= 0) {
        return toast(context, s('rename.none'));
      }
      final price = rule['price'] as int;
      final yes = await confirm(
        context,
        s('rename.title'),
        s(price > 0 ? 'rename.paid' : 'rename.free', {
          'price': context.number(price),
          'left': context.number(rule['left'] as int),
          'max': context.number(rule['max'] as int),
        }),
      );
      if (!yes || !mounted) return;
      session.update(
        await api.put('/users/me/display-name', {'displayName': _name.text}),
      );
    }
    final city = _city.text.trim();
    session.update(
      await api.patch('/users/me', {
        'bio': _bio.text.trim(),
        'city': city.isEmpty ? null : city,
        'country': _country,
      }),
    );
    if (mounted) {
      toast(context, context.s('saved'));
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final me = ref.watch(meProvider) ?? _me;
    const gap = SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(title: Text(s('editProfile'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Avatar(
              name: me.displayName,
              url: me.avatarUrl,
              size: 96,
              frame: ref.watch(meLookProvider).item('frame'),
            ),
          ),
          if (_upload != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(value: _upload),
            ),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              TextButton(
                onPressed: _upload != null ? null : () => _photo('avatar'),
                child: Text(s('changePhoto')),
              ),
              TextButton(
                onPressed: _upload != null
                    ? null
                    : () => _photo('avatar', moving: true),
                child: Text(s('gifPhoto')),
              ),
              TextButton(
                onPressed: _upload != null ? null : () => _photo('cover'),
                child: Text(s('changeCover')),
              ),
            ],
          ),
          gap,
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: s('displayName'),
              helperText: s('rename.hint'),
            ),
          ),
          gap,
          // The name used to sign in was chosen once and stays.
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lock_outline),
            title: Text(
              '@${me.username}',
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.start,
            ),
            subtitle: Text(s('usernameLocked')),
          ),
          gap,
          TextField(
            controller: _bio,
            maxLines: 4,
            minLines: 2,
            maxLength: 300,
            decoration: InputDecoration(labelText: s('bio')),
          ),
          gap,
          TextField(
            controller: _city,
            decoration: InputDecoration(labelText: s('city')),
          ),
          gap,
          ListTile(
            title: Text(s('country')),
            trailing: Text(placeText(context, null, _country) ?? s('notSet')),
            onTap: () async {
              final pick = await choose<String>(
                context,
                [
                  // The country can change, never go away: it is chosen right after signing up.
                  for (final e in countries.entries)
                    (
                      value: e.key,
                      label:
                          '${flagOf(e.key)}  ${s.arabic ? e.value.$1 : e.value.$2}',
                      icon: null,
                    ),
                ],
                title: s('country'),
                selected: _country,
              );
              if (pick != null) {
                setState(() => _country = pick.isEmpty ? null : pick);
              }
            },
          ),
          gap,
          BusyButton(label: s('save'), onPressed: _save),
        ],
      ),
    );
  }
}

class PrivacyScreen extends ConsumerWidget {
  const PrivacyScreen({super.key});

  /// Only rules that already have an effect, grouped as a person thinks of them.
  static const _groups = {
    'privacy.who': [
      'profile',
      'messages',
      'friendList',
      'stories',
      'tweetComments',
      'calls',
      'videoCalls',
      'invites',
    ],
    'privacy.seen': ['online', 'lastSeen'],
    'privacy.more': ['gifts', 'spending'],
  };
  static const _labels = {
    'everyone': 'everyone',
    'friends': 'friendsOnly',
    'nobody': 'nobody',
  };
  static const _icons = {
    'profile': Icons.badge_outlined,
    'messages': Icons.chat_bubble_outline,
    'calls': Icons.call_outlined,
    'videoCalls': Icons.videocam_outlined,
    'invites': Icons.mail_outline,
    'friendList': Icons.people_outline,
    'stories': Icons.auto_awesome_outlined,
    'tweetComments': Icons.mode_comment_outlined,
    'online': Icons.circle_outlined,
    'lastSeen': Icons.schedule,
    'gifts': Icons.card_giftcard,
    'spending': Icons.leaderboard_outlined,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final me = ref.watch(meProvider);
    if (me == null) return const SizedBox.shrink();
    final api = ref.read(apiProvider);
    final session = ref.read(sessionProvider.notifier);
    Future<void> flag(String key, bool v) => attempt(
      context,
      () async => session.update(await api.patch('/users/me', {key: v})),
    );
    Widget title(String key) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
      child: Text(
        s(key),
        style: context.text.labelLarge?.copyWith(
          color: context.colors.accentText,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    Widget toggle(String key, String help, IconData icon, bool value) =>
        SwitchListTile(
          secondary: Icon(icon),
          title: Text(s(key)),
          subtitle: Text(s(help)),
          value: value,
          onChanged: (v) => flag(key, v),
        );
    return Scaffold(
      appBar: AppBar(title: Text(s('privacy'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          title('privacy.chats'),
          toggle(
            'readReceipts',
            'readReceipts.help',
            Icons.done_all,
            me.readReceipts,
          ),
          toggle(
            'showTyping',
            'showTyping.help',
            Icons.keyboard_outlined,
            me.showTyping,
          ),
          toggle(
            'roomPresence',
            'roomPresence.help',
            Icons.meeting_room_outlined,
            me.roomPresence,
          ),
          for (final g in _groups.entries) ...[
            title(g.key),
            for (final f in g.value)
              ListTile(
                leading: Icon(_icons[f]),
                title: Text(s('p.$f')),
                subtitle: Text(s(_labels[me.privacy[f]] ?? 'everyone')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final pick = await choose<String>(
                    context,
                    [
                      for (final e in _labels.entries)
                        (value: e.key, label: s(e.value), icon: null),
                    ],
                    title: s('p.$f'),
                    selected: me.privacy[f],
                  );
                  if (pick == null || !context.mounted) return;
                  await attempt(
                    context,
                    () async => session.update(
                      await api.patch('/users/me/privacy', {f: pick}),
                    ),
                  );
                },
              ),
          ],
          ListTile(
            leading: const Icon(Icons.do_not_disturb_on_outlined),
            title: Text(s('invite.blocks')),
            subtitle: Text(s('invite.blocksHelp')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/invite-blocks'),
          ),
        ],
      ),
    );
  }
}

class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});
  @override
  ConsumerState<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends ConsumerState<SecurityScreen> {
  List<Json>? _devices;
  Object? _error;
  Api get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = mapList(await _api.get('/auth/devices'), (j) => j);
      if (mounted) {
        setState(() {
          _devices = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _createCode(bool replace) async {
    final s = context.s;
    if (replace &&
        !await confirm(context, s('replaceCode'), s('replaceCodeWarn'))) {
      return;
    }
    final res = asJson(await _api.post('/auth/recovery-code'));
    if (!mounted) return;
    final id = res['publicId'] as String, code = res['recoveryCode'] as String;
    await showDialog<void>(
      context: context,
      barrierDismissible:
          false, // shown once: an accidental tap must not lose it
      builder: (context) => AlertDialog(
        title: Text(s('recoveryCode')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s('codeOnce')),
              const SizedBox(height: 16),
              SelectableText(
                id,
                textDirection: TextDirection.ltr,
                style: context.text.titleLarge,
              ),
              const SizedBox(height: 8),
              SelectableText(
                code,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: context.text.titleMedium?.copyWith(
                  color: context.colors.accentText,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(
                text: '${s('publicId')}: $id\n${s('recoveryCode')}: $code',
              ),
            ),
            child: Text(s('copyBoth')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s('iSaved')),
          ),
        ],
      ),
    );
    ref.read(sessionProvider.notifier).update(await _api.get('/users/me'));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final has = ref.watch(meProvider)?.hasRecoveryCode ?? false;
    final hasPassword = ref.watch(meProvider)?.hasPassword ?? true;
    return Scaffold(
      appBar: AppBar(title: Text(s('security'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SizedBox(height: 4),
          Panel(
            children: [
              ListTile(
                leading: const Icon(Icons.key_outlined),
                title: Text(s(hasPassword ? 'changePassword' : 'setPassword')),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () => context.push('/password'),
              ),
            ],
          ),
          Section(s('recoveryCode')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s('saveCodeBody')),
                const SizedBox(height: 12),
                BusyButton(
                  label: s(has ? 'replaceCode' : 'createCode'),
                  primary: !has,
                  onPressed: () => _createCode(has),
                ),
              ],
            ),
          ),
          Section(s('devices')),
          if (_error != null)
            ErrorState(_error!, onRetry: _load)
          else if (_devices == null)
            loader
          else
            for (final d in _devices!)
              ListTile(
                leading: const Icon(Icons.smartphone),
                title: Text(d['name'] as String),
                subtitle: Text(
                  d['current'] == true
                      ? s('thisDevice')
                      : context.when(
                          DateTime.parse(d['lastUsedAt'] as String).toLocal(),
                        ),
                ),
                trailing: d['current'] == true
                    ? null
                    : BusyButton(
                        compact: true,
                        primary: false,
                        label: s('removeDevice'),
                        onPressed: () async {
                          await _api.delete('/auth/devices/${d['id']}');
                          await _load();
                        },
                      ),
              ),
          const SizedBox(height: 24),
          const Divider(),
          ListTile(
            textColor: Theme.of(context).colorScheme.error,
            iconColor: Theme.of(context).colorScheme.error,
            leading: const Icon(Icons.delete_forever_outlined),
            title: Text(
              s('deleteAccount'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            onTap: () async {
              if (await confirm(
                    context,
                    s('deleteAccount'),
                    s('deleteAccountWarn'),
                  ) &&
                  context.mounted) {
                await attempt(
                  context,
                  ref.read(sessionProvider.notifier).deleteAccount,
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  /// The sound of a private message and of other notices, inside the app and on the phone, and the buzz.
  static List<Widget> _sounds(
    BuildContext context,
    Json prefs,
    Future<void> Function(Json) save,
  ) {
    final s = context.s;
    String name(String? tone) => s('tone.${tone ?? 'default'}');
    Future<void> pick(
      String field,
      List<String> mine,
      List<String> others,
    ) async {
      final now = prefs[field] as String?;
      final tone = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final t in [...mine, ...others, 'default', 'none'])
                  ListTile(
                    leading: Icon(
                      t == now
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                    ),
                    title: Text(name(t)),
                    trailing: mine.contains(t) || others.contains(t)
                        ? IconButton(
                            tooltip: s('tone.listen'),
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () => ToneAudio.play(t),
                          )
                        : null,
                    onTap: () => Navigator.pop(context, t),
                  ),
              ],
            ),
          ),
        ),
      );
      if (tone != null && tone != now) await save({field: tone});
    }

    return [
      ListTile(
        title: Text(
          s('soundsTitle'),
          style: context.text.labelLarge?.copyWith(
            color: context.colors.accentText,
          ),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.chat_bubble_outline),
        title: Text(s('tone.message')),
        subtitle: Text(name(prefs['messageTone'] as String?)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => pick('messageTone', messageTones, noticeTones),
      ),
      ListTile(
        leading: const Icon(Icons.notifications_none),
        title: Text(s('tone.notice')),
        subtitle: Text(name(prefs['noticeTone'] as String?)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => pick('noticeTone', noticeTones, messageTones),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.volume_up_outlined),
        title: Text(s('tone.inApp')),
        subtitle: Text(s('tone.inAppHelp')),
        value: prefs['inAppSound'] != false,
        onChanged: (v) => save({'inAppSound': v}),
      ),
      SwitchListTile(
        secondary: const Icon(Icons.vibration),
        title: Text(s('tone.vibrate')),
        value: prefs['vibrate'] != false,
        onChanged: (v) => save({'vibrate': v}),
      ),
    ];
  }

  static const _kinds = {
    'message': 'n.message',
    'friend_request': 'k.friend_request',
    'friend_accept': 'k.friend_accept',
    'follow': 'k.follow',
    'mention': 'k.mention',
    'room': 'k.room',
    'group': 'k.group',
    'audio': 'k.audio',
    'story': 'k.story',
    'tweet': 'k.tweet',
    'gift': 'k.gift',
    'store': 'k.store',
    'support': 'k.support',
    'announcement': 'k.announcement',
    'growth': 'k.growth',
    'family': 'k.family',
    'meet': 'k.meet',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final me = ref.watch(meProvider);
    if (me == null) return const SizedBox.shrink();
    final prefs = me.notifications;
    final disabled = (prefs['disabled'] as List).cast<String>();
    final start = prefs['quietStart'] as int?, end = prefs['quietEnd'] as int?;
    Future<void> save(Json change) => attempt(
      context,
      () async => ref
          .read(sessionProvider.notifier)
          .update(
            await ref
                .read(apiProvider)
                .patch('/users/me/notifications', change),
          ),
    );
    TimeOfDay clock(int m) => TimeOfDay(hour: m ~/ 60, minute: m % 60);
    return Scaffold(
      appBar: AppBar(title: Text(s('notifications'))),
      body: ListView(
        children: [
          ..._sounds(context, prefs, save),
          const Divider(),
          for (final e in _kinds.entries)
            SwitchListTile(
              title: Text(s(e.value)),
              value: !disabled.contains(e.key),
              onChanged: (on) => save({
                'disabled': on
                    ? disabled.where((k) => k != e.key).toList()
                    : [...disabled, e.key],
              }),
            ),
          const Divider(),
          SwitchListTile(
            title: Text(s('quietHours')),
            value: start != null && end != null,
            onChanged: (on) => save({
              'quietStart': on ? 23 * 60 : null,
              'quietEnd': on ? 8 * 60 : null,
            }),
          ),
          if (start != null && end != null)
            ListTile(
              title: Text(
                s('quietBody', {
                  'from': clock(start).format(context),
                  'to': clock(end).format(context),
                }),
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () async {
                final a = await showTimePicker(
                  context: context,
                  initialTime: clock(start),
                );
                if (a == null || !context.mounted) return;
                final b = await showTimePicker(
                  context: context,
                  initialTime: clock(end),
                );
                if (b == null || !context.mounted) return;
                await save({
                  'quietStart': a.hour * 60 + a.minute,
                  'quietEnd': b.hour * 60 + b.minute,
                });
              },
            ),
        ],
      ),
    );
  }
}
