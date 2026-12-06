import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background.dart';
import 'cal_sync.dart';
import 'hooks.dart';
import 'db.dart';
import 'email_sync.dart';
import 'notifications.dart';
import 'pages/calendar_page.dart';
import 'pages/chat_page.dart';
import 'pages/notes_page.dart';
import 'pages/settings_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ro');
  await Notif.init(askPermission: false);
  runApp(const App());
  // Ce nu e necesar pentru primul ecran se face după ce aplicația a apărut.
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await Notif.init(); // cere permisiunea de notificări (o singură dată)
    try {
      await Background.init();
      await Background.apply(await EmailConfig.load());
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
    return MaterialApp(
      title: 'Organizator',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: seed,
          brightness: Brightness.dark,
          useMaterial3: true),
      home: const Home(),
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
    _refresh();
    _autoSync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      Db.changed.value++; // poate s-au adăugat evenimente din fundal
      _refresh();
      _autoSync();
    }
  }

  /// Rezumat, widget, notificări program + ce n-a ajuns încă în Google Calendar.
  Future<void> _refresh() async {
    await Hooks.refresh();
    try {
      await CalSync.syncAll();
    } catch (_) {}
  }

  /// La deschidere: verifică emailul dacă ultima verificare e mai veche de 15 min.
  Future<void> _autoSync() async {
    final cfg = await EmailConfig.load();
    if (!cfg.enabled || !cfg.complete) return;
    final p = await SharedPreferences.getInstance();
    final last = DateTime.tryParse(
        (p.getString('email_last_status') ?? '').split('|').first);
    if (last != null && DateTime.now().difference(last).inMinutes < 15) return;
    final r = await EmailSync.run();
    if (!mounted || r.added.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('✉️ ${r.added.length} evenimente noi adăugate din email')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(
          index: _i,
          children: const [CalendarPage(), NotesPage(), ChatPage(), SettingsPage()],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _i,
          onDestinationSelected: (i) => setState(() => _i = i),
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.calendar_month_outlined),
                selectedIcon: Icon(Icons.calendar_month),
                label: 'Calendar'),
            NavigationDestination(
                icon: Icon(Icons.sticky_note_2_outlined),
                selectedIcon: Icon(Icons.sticky_note_2),
                label: 'Notițe'),
            NavigationDestination(
                icon: Icon(Icons.auto_awesome_outlined),
                selectedIcon: Icon(Icons.auto_awesome),
                label: 'Asistent'),
            NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Setări'),
          ],
        ),
      );
}
