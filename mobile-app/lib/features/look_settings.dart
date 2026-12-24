import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../core/translate.dart';
import 'growth.dart' show featuresProvider;
import '../shared/widgets.dart';

/// How big the writing is in chats and rooms, tried on a sample, with a way back to the phone's size.
class TextSizeScreen extends ConsumerWidget {
  const TextSizeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final c = context.colors;
    final sizes = ref.watch(textSizesProvider);
    final set = ref.read(textSizesProvider.notifier);
    String percent(double v) => '${context.number((v * 100).round())}٪';
    Widget slider(String label, double value, ValueChanged<double> onChanged) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, top: 8),
              child: Text(
                '$label: ${percent(value)}',
                style: context.text.titleSmall,
              ),
            ),
            Slider(
              value: value,
              min: TextSizes.min,
              max: TextSizes.max,
              divisions: 16,
              label: percent(value),
              onChanged: onChanged,
            ),
          ],
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(s('textSize')),
        actions: [
          TextButton(
            onPressed: sizes.isDefault ? null : set.reset,
            child: Text(s('resetSize')),
          ),
        ],
      ),
      body: ListView(
        children: [
          // A sample, as a chat would show it.
          Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.canvas,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.line),
            ),
            child: ScaledText(
              factor: sizes.messages,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s('sampleName'),
                    style: context.text.labelMedium?.copyWith(
                      color: c.accentText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: c.panel,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      s('sampleMessage'),
                      style: context.text.bodyLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
          slider(
            s('textSize.messages'),
            sizes.messages,
            (v) => set.set(messages: v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ScaledText(
              factor: sizes.input,
              child: TextField(
                enabled: false,
                decoration: InputDecoration(hintText: s('write')),
              ),
            ),
          ),
          slider(s('textSize.input'), sizes.input, (v) => set.set(input: v)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(s('textSizeNote'), style: context.text.bodySmall),
          ),
        ],
      ),
    );
  }
}

/// Of all I bought and earned, the one thing that stands beside my name.
class NameMarkScreen extends ConsumerStatefulWidget {
  const NameMarkScreen({super.key});
  @override
  ConsumerState<NameMarkScreen> createState() => _NameMarkScreenState();
}

class _NameMarkScreenState extends ConsumerState<NameMarkScreen> {
  late Future<dynamic> _load = ref.read(apiProvider).get('/users/me/name-mark');

  Future<void> _choose(String key) async {
    await attempt(context, () async {
      await ref.read(apiProvider).put('/users/me/name-mark', {'mark': key});
      refreshMyLook(ref);
      if (mounted) {
        setState(
          () => _load = ref.read(apiProvider).get('/users/me/name-mark'),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final me = ref.watch(myCardProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s('nameMark'))),
      body: FutureBuilder<dynamic>(
        future: _load,
        builder: (context, snap) {
          if (snap.hasError) {
            return ErrorState(
              snap.error!,
              onRetry: () => setState(
                () => _load = ref.read(apiProvider).get('/users/me/name-mark'),
              ),
            );
          }
          if (!snap.hasData) return loader;
          final data = asJson(snap.data);
          final chosen = data['chosen'] as String;
          final options = mapList(data['options'], (o) => o);
          Widget row(String key, String title, Widget? mark) => ListTile(
            leading: Icon(
              chosen == key
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              color: chosen == key ? context.colors.accent : null,
            ),
            title: Row(
              children: [
                Flexible(child: Text(title)),
                if (mark != null) mark,
              ],
            ),
            onTap: chosen == key ? null : () => _choose(key),
          );
          return ListView(
            children: [
              if (me != null)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Center(
                    child: NameText.of(me, style: context.text.titleLarge),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(s('nameMarkBody'), style: context.text.bodySmall),
              ),
              const SizedBox(height: 8),
              row('auto', s('nameMark.auto'), null),
              row('none', s('nameMark.none'), null),
              const Divider(),
              if (options.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(s('nameMark.empty')),
                ),
              for (final o in options)
                row(
                  o['key'] as String,
                  _title(context, asJson(o['mark'])),
                  NameMark(asJson(o['mark']), size: 16),
                ),
            ],
          );
        },
      ),
    );
  }

  String _title(BuildContext context, Json mark) {
    final s = context.s;
    return switch (mark['type']) {
      'badge' => localName(asJson(mark['badge']), s.arabic),
      'pet' => s('nameMark.pet'),
      'status' => s('nameMark.status'),
      'family' => s('nameMark.family'),
      'vip' => 'VIP',
      _ => '',
    };
  }
}

/// Each language by its own name, so anyone finds theirs.
const languageNames = <String, String>{
  'ar': 'العربية', 'en': 'English', 'fr': 'Français', 'tr': 'Türkçe', //
  'es': 'Español', 'de': 'Deutsch', 'it': 'Italiano', 'pt': 'Português',
  'ru': 'Русский', 'fa': 'فارسی', 'ur': 'اردو', 'hi': 'हिन्दी',
  'id': 'Bahasa Indonesia', 'ms': 'Bahasa Melayu', 'bn': 'বাংলা', 'zh': '中文',
  'ja': '日本語', 'ko': '한국어', 'nl': 'Nederlands', 'sv': 'Svenska',
  'pl': 'Polski', 'uk': 'Українська', 'el': 'Ελληνικά', 'he': 'עברית',
};

/// Translation of messages, done on the phone.
class TranslateScreen extends ConsumerWidget {
  const TranslateScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.s;
    final choice = ref.watch(translateChoiceProvider);
    final set = ref.read(translateChoiceProvider.notifier).set;
    return Scaffold(
      appBar: AppBar(title: Text(s('translation'))),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(s('translateAbout')),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.auto_awesome_outlined),
            title: Text(s('translateAuto')),
            subtitle: Text(s('translateAutoBody')),
            value: choice.auto,
            onChanged: (on) => set(auto: on),
          ),
          Section(s('translateTo')),
          for (final code in [
            '',
            ...(ref.watch(featuresProvider).valueOrNull?['translateLanguages']
                        as List?)
                    ?.cast<String>() ??
                fallbackLanguages,
          ])
            ListTile(
              title: Text(
                code.isEmpty
                    ? s('translateAppLanguage')
                    : languageNames[code] ?? code,
              ),
              trailing: choice.to == code
                  ? Icon(Icons.check, color: context.colors.accentText)
                  : null,
              onTap: () => set(to: code),
            ),
        ],
      ),
    );
  }
}
