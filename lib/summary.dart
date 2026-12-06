import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agenda.dart';
import 'ai_summary.dart';
import 'db.dart';
import 'l10n.dart';
import 'models.dart';
import 'notifications.dart';

/// Rezumatul de dimineață: generat local (fără AI), programat pe 7 zile
/// înainte și refăcut la fiecare modificare.
class DailySummary {
  static Future<bool> enabled() async =>
      (await SharedPreferences.getInstance()).getBool('summary_on') ?? true;

  /// Minute de la miezul nopții (implicit 07:30).
  static Future<int> minute() async =>
      (await SharedPreferences.getInstance()).getInt('summary_min') ?? 450;

  static Future<void> setSettings(bool on, int min) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('summary_on', on);
    await p.setInt('summary_min', min);
    await reschedule();
  }

  static String dayText(List<Event> evs, List<Note> pinned) {
    final b = StringBuffer();
    if (evs.isEmpty) {
      b.write(tr('Nimic programat. Zi liberă!', 'Nothing scheduled. Free day!'));
    } else {
      b.write(evs
          .map((e) => '${e.timeLabel}  ${e.title}${e.priority ? ' ⭐' : ''}')
          .join('\n'));
    }
    if (pinned.isNotEmpty) {
      b.write('\n📌 ${pinned.take(3).map((n) => n.title).join(' · ')}');
      if (pinned.length > 3) b.write(' (+${pinned.length - 3})');
    }
    return b.toString();
  }

  static Future<void> reschedule() async {
    for (var i = 0; i < 7; i++) {
      await Notif.cancelId(Notif.summaryBase + i);
    }
    if (!await enabled()) return;
    final min = await minute();
    final pinned =
        (await Db.notes(onlyOpen: true)).where((n) => n.pinned).toList();
    final today = DateUtils.dateOnly(DateTime.now());
    for (var i = 0; i < 7; i++) {
      final day = DateTime(today.year, today.month, today.day + i);
      final when = day.add(Duration(minutes: min));
      if (!when.isAfter(DateTime.now())) continue;
      final evs = await Agenda.day(day);
      final ai = i == 0 ? await AiSummary.cached(day) : null;
      final body = ai == null ? dayText(evs, pinned) : '✨ $ai\n\n${dayText(evs, pinned)}';
      await Notif.at(
        Notif.summaryBase + i,
        '☀️ ${toBeginningOfSentenceCase(DateFormat('EEEE, d MMMM', L.loc).format(day))}',
        body,
        when,
        summary: true,
      );
    }
  }
}
