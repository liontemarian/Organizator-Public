import 'dart:convert';

import 'package:flutter/material.dart';

import 'agenda.dart';
import 'db.dart';
import 'gemini.dart';
import 'models.dart';

/// Program recurent dintr-un text JSON (fără Gemini).
class ScheduleImport {
  final List<Rule> rules;
  final bool? weekEven;
  ScheduleImport(this.rules, this.weekEven);

  /// Pare un import? (obiect cu "rules" sau listă de reguli)
  static bool looksLike(String text) {
    final t = text.trim();
    return (t.startsWith('{') || t.startsWith('[')) && t.contains('"days"');
  }

  static ScheduleImport parse(String text) {
    final d = jsonDecode(text.trim());
    final Map<String, dynamic> top =
        d is Map<String, dynamic> ? d : {'rules': d};
    bool? weekEven;
    final par = (top['this_week_parity'] ?? '').toString().toLowerCase();
    if (par.startsWith('par')) weekEven = true;
    if (par.startsWith('impar')) weekEven = false;
    final rules = <Rule>[];
    for (final x in (top['rules'] as List? ?? [])) {
      if (x is! Map) continue;
      final m = Map<String, dynamic>.from(x);
      for (final k in ['until', 'from', 'skip', 'category', 'priority']) {
        if (!m.containsKey(k) && top.containsKey(k)) m[k] = top[k];
      }
      final r = Gemini.parseRule(m);
      if (r != null) rules.add(r);
    }
    return ScheduleImport(rules, weekEven);
  }

  /// Evenimente de facultate puse separat (din chat/email) care se suprapun.
  Future<List<Event>> duplicates() async {
    final today = DateUtils.dateOnly(DateTime.now());
    var last = today.add(const Duration(days: 120));
    for (final r in rules) {
      if (r.until != null && r.until!.isAfter(last)) last = r.until!;
    }
    final parity = weekEven == null
        ? await Parity.load()
        : Parity(Parity.mondayOf(DateTime.now()), weekEven!);
    final end = last.add(const Duration(days: 1));
    final occ = Agenda.occurrences(rules, parity, today, end);
    return (await Db.range(today, end))
        .where((e) =>
            (e.source == 'chat' || e.source == 'email') &&
            e.category == 'master' &&
            occ.any((o) => o.overlaps(e)))
        .toList();
  }

  /// Salvează regulile (și paritatea), șterge dublurile. Returnează dublurile șterse.
  Future<List<Event>> apply({bool removeDuplicates = true}) async {
    final dupes = removeDuplicates ? await duplicates() : <Event>[];
    if (weekEven != null) await Parity.setCurrent(weekEven!);
    for (final r in rules) {
      await Db.saveRule(r);
    }
    for (final e in dupes) {
      await Db.delete(e);
    }
    return dupes;
  }
}
