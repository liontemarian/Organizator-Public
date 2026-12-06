import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import 'ai_summary.dart';
import 'hooks.dart';
import 'l10n.dart';
import 'notifications.dart';

const _taskName = 'reimprospatare';
const _uniqueName = 'organizator-refresh';

/// Rulează în fundal (proces separat), periodic: actualizează widgetul,
/// rezumatul de dimineață și (dacă e pornit) rezumatul scris de AI.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    await L.load();
    await Notif.init(askPermission: false);
    try {
      await AiSummary.generateIfNeeded();
    } catch (_) {}
    await Hooks.refresh();
    return true;
  });
}

class Background {
  static Future<void> init() async {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerPeriodicTask(
      _uniqueName,
      _taskName,
      frequency: const Duration(hours: 3),
      initialDelay: const Duration(minutes: 5),
    );
  }
}
