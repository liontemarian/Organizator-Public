import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'ai_summary.dart';
import 'app_settings.dart';
import 'background.dart';
import 'cal_sync.dart';
import 'db.dart';
import 'hooks.dart';
import 'l10n.dart';
import 'notifications.dart';
import 'pages/calendar_page.dart';
import 'pages/chat_page.dart';
import 'pages/notes_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/settings_page.dart';
import 'pages/stats_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await L.load();
  await AppSettings.load();
  await Notif.init(askPermission: false);
  runApp(const App());
  // Ce nu e necesar pentru primul ecran se face după ce aplicația a apărut.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    try {
      await Background.init();
    } catch (e) {
      debugPrint('Background indisponibil: $e');
    }
  });
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF3B5BDB);
    return AnimatedBuilder(
      animation: Listenable.merge([L.changed, AppSettings.theme, AppSettings.accepted]),
      builder: (context, _) => MaterialApp(
        key: ValueKey(L.loc),
        title: 'Organizator',
        debugShowCheckedModeBanner: false,
        locale: Locale(L.loc),
        supportedLocales: const [Locale('ro'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        themeMode: AppSettings.theme.value,
        theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
        darkTheme: ThemeData(
            colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
        home: AppSettings.accepted.value ? const Home() : const OnboardingPage(),
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int _i = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Notif.init(); // cere permisiunea de notificări (o singură dată)
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      Db.changed.value++;
      _refresh();
    }
  }

  /// Rezumat, widget, notificări program + ce n-a ajuns încă în Google Calendar.
  Future<void> _refresh() async {
    await Hooks.refresh();
    try {
      await CalSync.syncAll();
    } catch (_) {}
    try {
      if (await AiSummary.generateIfNeeded() != null) await Hooks.refresh();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(
          index: _i,
          children: const [
            CalendarPage(),
            NotesPage(),
            ChatPage(),
            StatsPage(),
            SettingsPage(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _i,
          onDestinationSelected: (i) => setState(() => _i = i),
          destinations: [
            NavigationDestination(
                icon: const Icon(Icons.calendar_month_outlined),
                selectedIcon: const Icon(Icons.calendar_month),
                label: tr('Calendar', 'Calendar')),
            NavigationDestination(
                icon: const Icon(Icons.sticky_note_2_outlined),
                selectedIcon: const Icon(Icons.sticky_note_2),
                label: tr('Notițe', 'Notes')),
            NavigationDestination(
                icon: const Icon(Icons.auto_awesome_outlined),
                selectedIcon: const Icon(Icons.auto_awesome),
                label: tr('Asistent', 'Assistant')),
            NavigationDestination(
                icon: const Icon(Icons.insights_outlined),
                selectedIcon: const Icon(Icons.insights),
                label: tr('Profil', 'Profile')),
            NavigationDestination(
                icon: const Icon(Icons.settings_outlined),
                selectedIcon: const Icon(Icons.settings),
                label: tr('Setări', 'Settings')),
          ],
        ),
      );
}
