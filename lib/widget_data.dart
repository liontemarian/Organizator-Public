import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agenda.dart';

/// Pregătește textul widgetului pentru următoarele 8 zile. Widgetul (cod Android)
/// citește direct din preferințe ziua curentă, deci rămâne corect și după miezul
/// nopții fără să deschizi aplicația.
class WidgetData {
  static const _ch = MethodChannel('organizator/native');

  static Future<void> update() async {
    final p = await SharedPreferences.getInstance();
    final today = DateUtils.dateOnly(DateTime.now());
    final evs = await Agenda.range(
        today, DateTime(today.year, today.month, today.day + 8));
    final keep = <String>{};
    for (var i = 0; i < 8; i++) {
      final day = DateTime(today.year, today.month, today.day + i);
      final key = 'widget_d_${Agenda.dayKey(day)}';
      keep.add(key);
      final lines = evs
          .where((e) => DateUtils.isSameDay(e.start, day))
          .map((e) => '${e.timeLabel}  ${e.title}${e.priority ? ' ⭐' : ''}')
          .join('\n');
      await p.setString(key, lines);
    }
    for (final k in p.getKeys().where((k) => k.startsWith('widget_d_'))) {
      if (!keep.contains(k)) await p.remove(k);
    }
    try {
      await _ch.invokeMethod('updateWidget');
    } catch (_) {
      // În fundal canalul nu există; widgetul se reîmprospătează singur periodic.
    }
  }
}
