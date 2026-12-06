import 'dart:async';

import 'package:flutter/foundation.dart';

import 'agenda.dart';
import 'db.dart';
import 'notifications.dart';
import 'summary.dart';
import 'widget_data.dart';

/// Ce trebuie actualizat după orice modificare de date:
/// rezumatul de dimineață, widgetul și notificările pentru programul recurent.
class Hooks {
  static Timer? _t;

  /// Grupează modificările rapide (ex. 9 evenimente adăugate odată).
  static void afterChange() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 800), refresh);
  }

  static Future<void> refresh() async {
    try {
      await DailySummary.reschedule();
    } catch (e) {
      debugPrint('Rezumat: $e');
    }
    try {
      await WidgetData.update();
    } catch (e) {
      debugPrint('Widget: $e');
    }
    try {
      final now = DateTime.now();
      final rules = await Db.rules(onlyActive: true);
      final parity = await Parity.load();
      await Notif.scheduleRules(Agenda.occurrences(
          rules, parity, now, now.add(const Duration(days: 14))));
    } catch (e) {
      debugPrint('Reguli: $e');
    }
  }
}
