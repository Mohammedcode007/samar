import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/router.dart';
import 'core/settings.dart';
import 'core/socket.dart';
import 'core/store.dart';
import 'core/theme.dart';
import 'features/gifts.dart';
import 'shared/connection_bar.dart';
import 'features/growth.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await initializeDateFormatting();
  runApp(
    ProviderScope(
      overrides: [storeProvider.overrideWithValue(Store(prefs))],
      child: const SamarApp(),
    ),
  );
}

class SamarApp extends ConsumerStatefulWidget {
  const SamarApp({super.key});
  @override
  ConsumerState<SamarApp> createState() => _SamarAppState();
}

class _SamarAppState extends ConsumerState<SamarApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ref.read(socketProvider).nudge();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Samar',
    debugShowCheckedModeBanner: false,
    theme: samarTheme(
      Brightness.light,
      ember: ref.watch(designProvider) == 'ember',
    ),
    darkTheme: samarTheme(
      Brightness.dark,
      ember: ref.watch(designProvider) == 'ember',
    ),
    themeMode: ref.watch(themeProvider),
    locale: ref.watch(localeProvider),
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    routerConfig: ref.watch(routerProvider),
    builder: (context, child) => GiftNews(
      onOpen: (id) => ref.read(routerProvider).push('/rooms/$id'),
      child: ConnectionBar(
        child: GrowthNews(child: child ?? const SizedBox.shrink()),
      ),
    ),
  );
}
