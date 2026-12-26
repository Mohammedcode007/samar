import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../shared/widgets.dart';
import 'people.dart';

/// After signing up (and for older accounts without one), the country comes first: it shows as a flag
/// on the profile, and helps find people and rooms nearby.
class CountryScreen extends ConsumerStatefulWidget {
  const CountryScreen({super.key});
  @override
  ConsumerState<CountryScreen> createState() => _CountryScreenState();
}

class _CountryScreenState extends ConsumerState<CountryScreen> {
  String _q = '';
  String? _pick;

  Future<void> _save() async {
    final pick = _pick;
    if (pick == null) return;
    final session = ref.read(sessionProvider.notifier);
    session.update(
      await ref.read(apiProvider).patch('/users/me', {'country': pick}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final q = _q.trim().toLowerCase();
    final list = [
      for (final e in countries.entries)
        if (q.isEmpty ||
            e.value.$1.contains(q) ||
            e.value.$2.toLowerCase().contains(q) ||
            e.key.toLowerCase() == q)
          e,
    ];
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 24),
              const Text('🌍', style: TextStyle(fontSize: 56)),
              const SizedBox(height: 8),
              Text(s('country.title'), style: context.text.headlineSmall),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
                child: Text(
                  s('country.why'),
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: s('country.search'),
                  ),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.05,
                  ),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final e = list[i];
                    final on = _pick == e.key;
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => setState(() => _pick = e.key),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: on
                              ? context.colors.accent.withValues(alpha: .18)
                              : context.colors.panel,
                          border: Border.all(
                            color: on
                                ? context.colors.accent
                                : context.colors.line,
                            width: on ? 2 : 1,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              flagOf(e.key),
                              style: const TextStyle(fontSize: 34),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              s.arabic ? e.value.$1 : e.value.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.labelMedium,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: BusyButton(
                    label: _pick == null
                        ? s('country.pick')
                        : '${flagOf(_pick)}  ${s('country.go')}',
                    onPressed: _pick == null ? null : _save,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
