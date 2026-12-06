import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'email_sync.dart';
import 'hooks.dart';
import 'notifications.dart';

const _taskName = 'verificare-email';
const _uniqueName = 'organizator-email';

/// Rulează în fundal (proces separat), periodic.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting('ro');
    await Notif.init(askPermission: false);
    final cfg = await EmailConfig.load();
    if (!cfg.enabled || !cfg.complete) return true;
    await EmailSync.run(notify: true);
    await Hooks.refresh(); // rezumat + widget cu ce s-a adăugat
    return true; // nu cerem reîncercare; următoarea rulare periodică vine oricum
  });
}

class Background {
  static Future<void> init() async {
    await Workmanager().initialize(callbackDispatcher);
  }

  /// Pornește sau oprește verificarea periodică după setări.
  static Future<void> apply(EmailConfig cfg, {bool force = false}) async {
    final p = await SharedPreferences.getInstance();
    final sig = '${cfg.enabled && cfg.complete}|${cfg.intervalMinutes}';
    if (!force && p.getString('bg_sig') == sig) return;
    await p.setString('bg_sig', sig);
    await Workmanager().cancelByUniqueName(_uniqueName);
    if (!cfg.enabled || !cfg.complete) return;
    await Workmanager().registerPeriodicTask(
      _uniqueName,
      _taskName,
      frequency: Duration(minutes: cfg.intervalMinutes < 15 ? 15 : cfg.intervalMinutes),
      initialDelay: const Duration(minutes: 1),
      constraints: Constraints(networkType: NetworkType.connected),
    );
  }
}
