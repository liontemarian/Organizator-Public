import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agenda.dart';
import 'ai.dart';
import 'db.dart';
import 'l10n.dart';

/// Rezumatul zilei scris de AI (cu cheia proprie a utilizatorului).
/// Se salvează în preferințe, de unde îl citesc widgetul și notificarea de dimineață.
class AiSummary {
  static Future<bool> enabled() async =>
      (await SharedPreferences.getInstance()).getBool('ai_summary_on') ?? false;

  static Future<void> setEnabled(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ai_summary_on', v);
    if (!v) {
      for (final k in p.getKeys().where((k) => k.startsWith('widget_ai_'))) {
        await p.remove(k);
      }
    }
  }

  static String keyFor(DateTime d) => 'widget_ai_${Agenda.dayKey(d)}';

  static Future<String?> cached(DateTime d) async =>
      (await SharedPreferences.getInstance()).getString(keyFor(d));

  /// Generează rezumatul de azi dacă lipsește sau dacă programul s-a schimbat.
  /// Întoarce textul (sau null dacă e oprit / nu există cheie).
  static Future<String?> generateIfNeeded({bool force = false}) async {
    if (!await enabled()) return null;
    final cfg = await AiConfig.load();
    if (!cfg.ready) return null;
    final p = await SharedPreferences.getInstance();
    final today = DateUtils.dateOnly(DateTime.now());
    final evs = await Agenda.range(today, DateTime(today.year, today.month, today.day + 2));
    final pinned = (await Db.notes(onlyOpen: true)).where((n) => n.pinned).take(5);
    final f = DateFormat('EEE HH:mm', 'en');
    final data = StringBuffer()
      ..writeln('Now: ${DateFormat('EEEE yyyy-MM-dd HH:mm', 'en').format(DateTime.now())}')
      ..writeln('Events today and tomorrow:');
    for (final e in evs) {
      data.writeln('- ${f.format(e.start)}–${DateFormat('HH:mm').format(e.effectiveEnd)} '
          '${e.title} [${e.category}]${e.priority ? ' [important]' : ''}');
    }
    if (evs.isEmpty) data.writeln('(nothing scheduled)');
    for (final n in pinned) {
      data.writeln('Pinned note: ${n.title}');
    }
    final sig = '${L.loc}|${data.toString().split('\n').skip(1).join('|')}';
    final key = keyFor(today);
    if (!force && p.getString('ai_sum_sig') == sig && p.getString(key) != null) {
      return p.getString(key);
    }
    final lang = L.en ? 'English' : 'Romanian';
    final text = await Ai.complete(
      cfg,
      system: 'You write a very short daily briefing for a phone home-screen widget, in $lang. '
          'Maximum 3 short sentences, no lists, no markdown, no greetings. Mention what matters today, '
          'overlaps (conflicts) if any, when the user is free, and anything important tomorrow.',
      text: data.toString(),
      json: false,
    );
    final clean = text.trim().replaceAll(RegExp(r'[*#_`]'), '');
    if (clean.isEmpty) return null;
    await p.setString(key, clean);
    await p.setString('ai_sum_sig', sig);
    // Păstrăm doar ultimele zile.
    for (final k in p.getKeys().where((k) => k.startsWith('widget_ai_'))) {
      final d = DateTime.tryParse(k.substring('widget_ai_'.length));
      if (d != null && d.isBefore(today.subtract(const Duration(days: 2)))) {
        await p.remove(k);
      }
    }
    return clean;
  }
}
