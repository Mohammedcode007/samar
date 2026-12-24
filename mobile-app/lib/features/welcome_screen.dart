import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../fx/fx.dart';
import '../shared/widgets.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Ambient(child: Center(child: Logo(size: 72))),
  );
}

/// The same rule as the server, so a mistake shows before anything is sent.
/// A username as the server keeps it: small letters, and Arabic or Persian digits made plain.
String cleanUsername(String name) => name.trim().toLowerCase().replaceAllMapped(
  RegExp('[٠-٩۰-۹]'),
  (m) => '${(m[0]!.codeUnitAt(0) & 0xF) % 10}',
);

bool validUsername(String name) =>
    RegExp(r'^[a-z](?:[a-z0-9]|[._](?=[a-z0-9])){2,19}$')
        .hasMatch(cleanUsername(name));

class PasswordField extends StatefulWidget {
  const PasswordField(
    this.controller, {
    super.key,
    required this.label,
    this.hint,
    this.isNew = false,
    this.onChanged,
    this.onDone,
  });
  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool isNew;
  final VoidCallback? onChanged, onDone;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _shown = false;
  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: !_shown,
    autocorrect: false,
    enableSuggestions: false,
    textDirection: TextDirection.ltr,
    autofillHints: [
      widget.isNew ? AutofillHints.newPassword : AutofillHints.password,
    ],
    onChanged: (_) => widget.onChanged?.call(),
    onSubmitted: (_) => widget.onDone?.call(),
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.hint,
      suffixIcon: IconButton(
        tooltip: context.s(_shown ? 'hidePassword' : 'showPassword'),
        icon: Icon(
          _shown ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 19,
        ),
        onPressed: () => setState(() => _shown = !_shown),
      ),
    ),
  );
}

/// Sign in, or make an account: a username and a password.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});
  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final _username = TextEditingController(),
      _password = TextEditingController(),
      _name = TextEditingController(),
      _invite = TextEditingController();
  String? _inviter;
  bool _isNew = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _name.dispose();
    _invite.dispose();
    super.dispose();
  }

  bool get _ready => _isNew
      ? validUsername(_username.text) && _password.text.length >= 8
      : _username.text.trim().isNotEmpty && _password.text.isNotEmpty;

  void _edited() => setState(() => _error = null);

  @override
  void initState() {
    super.initState();
    // Keyboards and password managers can fill a field without typing in it, so the button
    // follows the fields themselves.
    _username.addListener(_filled);
    _password.addListener(_filled);
    _guess();
  }

  void _filled() {
    if (mounted) setState(() {});
  }

  /// Whoever came from the link of a friend finds its code written already, and may remove it.
  Future<void> _guess() async {
    try {
      final g = await ref.read(apiProvider).guessInvite();
      if (g == null || !mounted || _invite.text.isNotEmpty) return;
      setState(() {
        _invite.text = g['code'] as String;
        _inviter = g['name'] as String;
      });
    } on ApiException {
      // The code can still be typed.
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_ready) {
      // Say what is missing instead of leaving a button that does nothing.
      final s = context.s;
      setState(
        () => _error = _isNew && !validUsername(_username.text)
            ? s('usernameBad')
            : _isNew
            ? s('passwordHint')
            : s('fillBoth'),
      );
      return;
    }
    _busy = true;
    final session = ref.read(sessionProvider.notifier);
    final username = cleanUsername(_username.text);
    try {
      _isNew
          ? await session.register(
              username,
              _password.text,
              _name.text.trim(),
              _invite.text.trim(),
            )
          : await session.login(username, _password.text);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      _busy = false;
    }
  }

  Future<void> _fresh() async {
    if (await confirm(
      context,
      context.s('newAccount'),
      context.s('newAccountWarn'),
    )) {
      await ref.read(sessionProvider.notifier).forgetAccount();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final session = ref.watch(sessionProvider);
    final out = session is SignedOut ? session : const SignedOut();
    final lang = ref.watch(localeProvider).languageCode;
    final error = _error ?? out.reason;
    final typed = _username.text.trim();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        actions: [
          TextButton(
            onPressed: () => ref
                .read(localeProvider.notifier)
                .set(lang == 'ar' ? 'en' : 'ar'),
            child: Text(lang == 'ar' ? 'English' : 'العربية'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Ambient(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: Logo(size: 76)),
                      const SizedBox(height: 14),
                      Text(
                        s('app'),
                        textAlign: TextAlign.center,
                        style: context.text.displayLarge,
                      ),
                      Text(
                        s('tagline'),
                        textAlign: TextAlign.center,
                        style: context.text.bodySmall,
                      ),
                      const SizedBox(height: 24),
                      if (out.canReturn)
                        BusyButton(
                          label: s('return'),
                          onPressed: () =>
                              ref.read(sessionProvider.notifier).resume(),
                        )
                      else ...[
                        _Switch(
                          isNew: _isNew,
                          onChanged: (v) => setState(() {
                            _isNew = v;
                            _error = null;
                          }),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _username,
                          textDirection: TextDirection.ltr,
                          autocorrect: false,
                          enableSuggestions: false,
                          textInputAction: TextInputAction.next,
                          autofillHints: [
                            _isNew
                                ? AutofillHints.newUsername
                                : AutofillHints.username,
                          ],
                          onChanged: (_) => _edited(),
                          decoration: InputDecoration(
                            labelText: s('username'),
                            helperText: _isNew ? s('usernameBad') : null,
                            helperMaxLines: 2,
                            suffixIcon: _isNew && validUsername(typed)
                                ? Icon(
                                    Icons.check,
                                    size: 18,
                                    color: context.colors.good,
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(height: 12),
                        PasswordField(
                          _password,
                          label: s('password'),
                          hint: _isNew ? s('passwordHint') : null,
                          isNew: _isNew,
                          onChanged: _edited,
                          onDone: _submit,
                        ),
                        if (_isNew) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _name,
                            decoration: InputDecoration(
                              labelText: s('displayNameOptional'),
                              helperText: s('displayNameHint'),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _invite,
                            textDirection: TextDirection.ltr,
                            decoration: InputDecoration(
                              labelText: s('inviteCodeOptional'),
                              helperText: _inviter == null
                                  ? s('inviteCodeHint')
                                  : s('invitedBy', {'name': _inviter!}),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        BusyButton(
                          label: s(_isNew ? 'register' : 'login'),
                          onPressed: _submit,
                        ),
                      ],
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            error,
                            textAlign: TextAlign.center,
                            style: context.text.bodyMedium?.copyWith(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      if (out.canReturn)
                        TextButton(
                          onPressed: _fresh,
                          child: Text(s('newAccount')),
                        )
                      else if (!_isNew)
                        TextButton(
                          onPressed: () => context.push('/recover'),
                          child: Text(s('forgot')),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two halves of one pill.
class _Switch extends StatelessWidget {
  const _Switch({required this.isNew, required this.onChanged});
  final bool isNew;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final side in const [false, true])
            Expanded(
              child: Semantics(
                button: true,
                selected: side == isNew,
                child: Material(
                  color: side == isNew ? c.panel : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onChanged(side),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Text(
                        context.s(side ? 'register' : 'login'),
                        textAlign: TextAlign.center,
                        style: context.text.labelLarge?.copyWith(
                          color: side == isNew ? c.accentText : c.dim,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A forgotten password: the recovery code lets the owner choose a new one.
class RecoverScreen extends ConsumerStatefulWidget {
  const RecoverScreen({super.key});
  @override
  ConsumerState<RecoverScreen> createState() => _RecoverScreenState();
}

class _RecoverScreenState extends ConsumerState<RecoverScreen> {
  final _account = TextEditingController(),
      _code = TextEditingController(),
      _password = TextEditingController();

  @override
  void dispose() {
    _account.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final ready =
        _account.text.trim().length >= 3 &&
        _code.text.trim().length >= 20 &&
        _password.text.length >= 8;
    return Scaffold(
      appBar: AppBar(title: Text(s('recoverTitle'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(s('forgotBody'), style: context.text.bodyMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _account,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: s('usernameOrId')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            textDirection: TextDirection.ltr,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: s('recoveryCode'),
              hintText: 'XXXXX-XXXXX-XXXXX-XXXXX',
              hintTextDirection: TextDirection.ltr,
            ),
          ),
          const SizedBox(height: 12),
          PasswordField(
            _password,
            label: s('newPassword'),
            hint: s('passwordHint'),
            isNew: true,
            onChanged: () => setState(() {}),
          ),
          const SizedBox(height: 18),
          BusyButton(
            label: s('recover'),
            onPressed: ready
                ? () => ref
                      .read(sessionProvider.notifier)
                      .recover(
                        _account.text.trim().toLowerCase(),
                        _code.text.trim(),
                        _password.text,
                      )
                : null,
          ),
          const SizedBox(height: 16),
          Text(
            s('forgotNoCode'),
            textAlign: TextAlign.center,
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}

class PasswordScreen extends ConsumerStatefulWidget {
  const PasswordScreen({super.key});
  @override
  ConsumerState<PasswordScreen> createState() => _PasswordScreenState();
}

class _PasswordScreenState extends ConsumerState<PasswordScreen> {
  final _current = TextEditingController(), _new = TextEditingController();

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final has = ref.watch(meProvider)?.hasPassword ?? true;
    final ready = _new.text.length >= 8 && (!has || _current.text.isNotEmpty);
    return Scaffold(
      appBar: AppBar(title: Text(s(has ? 'changePassword' : 'setPassword'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (has) ...[
            PasswordField(
              _current,
              label: s('currentPassword'),
              onChanged: () => setState(() {}),
            ),
            const SizedBox(height: 12),
          ],
          PasswordField(
            _new,
            label: s('newPassword'),
            hint: s('passwordHint'),
            isNew: true,
            onChanged: () => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text(s('passwordNote'), style: context.text.bodySmall),
          const SizedBox(height: 18),
          BusyButton(
            label: s('save'),
            onPressed: !ready
                ? null
                : () async {
                    final me = await ref.read(apiProvider).put(
                      '/auth/password',
                      {
                        if (has) 'current': _current.text,
                        'password': _new.text,
                      },
                    );
                    ref.read(sessionProvider.notifier).update(me);
                    if (context.mounted) {
                      toast(context, s('passwordSaved'));
                      context.pop();
                    }
                  },
          ),
        ],
      ),
    );
  }
}
