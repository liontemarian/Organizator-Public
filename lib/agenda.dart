import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'models.dart';

/// Paritatea săptămânilor, raportată la o săptămână de referință aleasă de utilizator.
class Parity {
  /// Luni din săptămâna de referință și dacă aceea e pară.
  final DateTime refMonday;
  final bool refEven;
  Parity(this.refMonday, this.refEven);

  static DateTime mondayOf(DateTime d) {
    final day = DateUtils.dateOnly(d);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  /// Numărul săptămânii ISO (folosit doar ca valoare implicită).
  static int isoWeek(DateTime d) {
    final thursday = d.add(Duration(days: 4 - d.weekday));
    final jan1 = DateTime(thursday.year, 1, 1);
    return thursday.difference(jan1).inDays ~/ 7 + 1;
  }

  static Future<Parity> load() async {
    final p = await SharedPreferences.getInstance();
    final ms = p.getInt('parity_ref_monday');
    if (ms == null) {
      final m = mondayOf(DateTime.now());
      return Parity(m, isoWeek(m).isEven);
    }
    return Parity(DateTime.fromMillisecondsSinceEpoch(ms),
        p.getBool('parity_ref_even') ?? true);
  }

  /// „Săptămâna aceasta este pară/impară.”
  static Future<void> setCurrent(bool even) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(
        'parity_ref_monday', mondayOf(DateTime.now()).millisecondsSinceEpoch);
    await p.setBool('parity_ref_even', even);
  }

  bool isEven(DateTime d) {
    // Calcul pe zile calendaristice (rotunjit), ca ora de vară să nu strice nimic.
    final weeks =
        (mondayOf(d).difference(refMonday).inHours / 24 / 7).round();
    return weeks.isEven ? refEven : !refEven;
  }

  bool matches(Rule r, DateTime d) {
    if (r.parity == 0) return true;
    return (r.parity == 1) == isEven(d);
  }
}

class Agenda {
  static final _key = DateFormat('yyyy-MM-dd');
  static String dayKey(DateTime d) => _key.format(d);

  /// Aparițiile regulilor recurente între [from] și [to] (exclusiv).
  static List<Event> occurrences(
      List<Rule> rules, Parity parity, DateTime from, DateTime to) {
    final out = <Event>[];
    var d = DateUtils.dateOnly(from);
    final last = DateUtils.dateOnly(to);
    while (d.isBefore(last) || d == last) {
      for (final r in rules) {
        if (!r.active || !r.hasDay(d.weekday) || !parity.matches(r, d)) continue;
        if (r.from != null && d.isBefore(DateUtils.dateOnly(r.from!))) continue;
        if (r.until != null && d.isAfter(DateUtils.dateOnly(r.until!))) continue;
        if (r.skip.contains(dayKey(d))) continue;
        final start = d.add(Duration(minutes: r.startMin));
        var end = d.add(Duration(minutes: r.endMin));
        if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
        if (start.isBefore(from) || !start.isBefore(to)) continue;
        out.add(Event(
          title: r.title,
          start: start,
          end: end,
          category: r.category,
          priority: r.priority,
          reminderMinutes: r.reminderMinutes,
          source: 'recurent',
          ruleId: r.id,
        ));
      }
      d = DateTime(d.year, d.month, d.day + 1);
    }
    return out;
  }

  /// Evenimente + apariții recurente, sortate.
  static Future<List<Event>> range(DateTime from, DateTime to) async {
    final evs = await Db.range(from, to);
    final rules = await Db.rules(onlyActive: true);
    final parity = await Parity.load();
    return [...evs, ...occurrences(rules, parity, from, to)]
      ..sort((a, b) => a.start.compareTo(b.start));
  }

  static Future<List<Event>> day(DateTime d) {
    final s = DateUtils.dateOnly(d);
    return range(s, DateTime(s.year, s.month, s.day + 1));
  }

  /// Ce se suprapune cu [e] (în afară de el însuși).
  static Future<List<Event>> conflicts(Event e) async {
    final s = DateUtils.dateOnly(e.start);
    final all = await range(s.subtract(const Duration(hours: 12)),
        DateTime(s.year, s.month, s.day + 1, 12));
    return all.where((o) {
      if (e.id != null && o.id == e.id) return false;
      if (e.ruleId != null && o.ruleId == e.ruleId) return false;
      return e.overlaps(o);
    }).toList();
  }

  /// Toate perechile care se suprapun dintr-o listă (ex. următoarele 30 de zile).
  /// Aparițiile aceleiași reguli nu se pun în conflict între ele.
  static List<(Event, Event)> allConflicts(List<Event> evs) {
    final list = [...evs]..sort((a, b) => a.start.compareTo(b.start));
    final out = <(Event, Event)>[];
    for (var i = 0; i < list.length; i++) {
      final a = list[i];
      for (var j = i + 1; j < list.length; j++) {
        final b = list[j];
        if (!b.start.isBefore(a.effectiveEnd)) break;
        if (a.ruleId != null && a.ruleId == b.ruleId) continue;
        if (a.id != null && a.id == b.id) continue;
        if (a.overlaps(b)) out.add((a, b));
      }
    }
    return out;
  }

  static String conflictText(List<Event> c) =>
      c.map((o) => '${o.title} (${o.timeLabel})').join(', ');
}
