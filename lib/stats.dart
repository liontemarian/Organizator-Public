import 'agenda.dart';
import 'models.dart';

/// Statistici de timp pentru o perioadă (calcul pur, testat automat).
class StatsResult {
  final DateTime from;
  final DateTime to;
  final int days;

  /// Minute ocupate per categorie (suprapunerile din aceeași categorie se numără o dată).
  final Map<String, int> byCategory;

  /// Minute ocupate în total (suprapunerile se numără o dată).
  final int busy;

  /// Minute în orele în care ești treaz și cât din ele e liber.
  final int awake;
  final int free;

  /// Minute ocupate, respectiv libere, însumate pe ziua săptămânii (1 = luni).
  final Map<int, int> busyByWeekday;
  final Map<int, int> freeByWeekday;
  final Map<int, int> daysByWeekday;

  /// Ore de muncă în weekend.
  final int weekendWork;
  final int conflicts;

  StatsResult({
    required this.from,
    required this.to,
    required this.days,
    required this.byCategory,
    required this.busy,
    required this.awake,
    required this.free,
    required this.busyByWeekday,
    required this.freeByWeekday,
    required this.daysByWeekday,
    required this.weekendWork,
    required this.conflicts,
  });

  int cat(String c) => byCategory[c] ?? 0;
  double perDay(int minutes) => days == 0 ? 0 : minutes / days;

  double avgBusy(int wd) =>
      (daysByWeekday[wd] ?? 0) == 0 ? 0 : (busyByWeekday[wd] ?? 0) / daysByWeekday[wd]!;
  double avgFree(int wd) =>
      (daysByWeekday[wd] ?? 0) == 0 ? 0 : (freeByWeekday[wd] ?? 0) / daysByWeekday[wd]!;

  /// Ziua săptămânii cu cel mai mult timp ocupat / liber (în medie).
  int? get busiestWeekday => _best((wd) => avgBusy(wd));
  int? get freestWeekday => _best((wd) => avgFree(wd));

  int? _best(double Function(int) f) {
    int? best;
    var v = -1.0;
    for (var wd = 1; wd <= 7; wd++) {
      if ((daysByWeekday[wd] ?? 0) == 0) continue;
      if (f(wd) > v) {
        v = f(wd);
        best = wd;
      }
    }
    return best;
  }
}

class Stats {
  /// Lungimea reuniunii intervalelor [start, end) (minute).
  static int unionLength(List<(int, int)> iv) {
    if (iv.isEmpty) return 0;
    final l = [...iv]..sort((a, b) => a.$1.compareTo(b.$1));
    var total = 0;
    var (s, e) = l.first;
    for (final (a, b) in l.skip(1)) {
      if (a <= e) {
        if (b > e) e = b;
      } else {
        total += e - s;
        s = a;
        e = b;
      }
    }
    return total + (e - s);
  }

  /// [awakeFrom]/[awakeTo] = minute de la miezul nopții (ex. 7:00 → 420).
  static StatsResult compute(List<Event> evs, DateTime from, DateTime to,
      {int awakeFrom = 420, int awakeTo = 1380}) {
    final byCat = <String, int>{};
    final busyWd = <int, int>{};
    final freeWd = <int, int>{};
    final daysWd = <int, int>{};
    var busy = 0, awake = 0, free = 0, weekendWork = 0, days = 0;

    for (var d = DateTime(from.year, from.month, from.day);
        d.isBefore(to);
        d = DateTime(d.year, d.month, d.day + 1)) {
      days++;
      final dayStart = d;
      final dayEnd = DateTime(d.year, d.month, d.day + 1);
      final aStart = d.add(Duration(minutes: awakeFrom));
      var aEnd = d.add(Duration(minutes: awakeTo));
      if (!aEnd.isAfter(aStart)) aEnd = aEnd.add(const Duration(days: 1));

      (int, int)? clip(Event e, DateTime s, DateTime t) {
        final a = e.start.isAfter(s) ? e.start : s;
        final b = e.effectiveEnd.isBefore(t) ? e.effectiveEnd : t;
        if (!b.isAfter(a)) return null;
        return (a.difference(s).inMinutes, b.difference(s).inMinutes);
      }

      final all = <(int, int)>[];
      final inAwake = <(int, int)>[];
      final perCat = <String, List<(int, int)>>{};
      for (final e in evs) {
        final c = clip(e, dayStart, dayEnd);
        if (c != null) {
          all.add(c);
          perCat.putIfAbsent(e.category, () => []).add(c);
        }
        final w = clip(e, aStart, aEnd);
        if (w != null) inAwake.add(w);
      }
      final dayBusy = unionLength(all);
      final awakeLen = aEnd.difference(aStart).inMinutes;
      final dayFree = awakeLen - unionLength(inAwake);
      busy += dayBusy;
      awake += awakeLen;
      free += dayFree;
      perCat.forEach((k, v) => byCat[k] = (byCat[k] ?? 0) + unionLength(v));
      busyWd[d.weekday] = (busyWd[d.weekday] ?? 0) + dayBusy;
      freeWd[d.weekday] = (freeWd[d.weekday] ?? 0) + dayFree;
      daysWd[d.weekday] = (daysWd[d.weekday] ?? 0) + 1;
      if (d.weekday >= 6) weekendWork += unionLength(perCat['job'] ?? const []);
    }

    final inRange = evs.where((e) => e.start.isBefore(to) && e.effectiveEnd.isAfter(from)).toList();
    return StatsResult(
      from: from,
      to: to,
      days: days,
      byCategory: byCat,
      busy: busy,
      awake: awake,
      free: free,
      busyByWeekday: busyWd,
      freeByWeekday: freeWd,
      daysByWeekday: daysWd,
      weekendWork: weekendWork,
      conflicts: Agenda.allConflicts(inRange).length,
    );
  }

  /// „12 h 30 min”.
  static String fmt(num minutes) {
    final m = minutes.round();
    final h = m ~/ 60;
    final r = m % 60;
    if (h == 0) return '$r min';
    if (r == 0) return '$h h';
    return '$h h $r min';
  }
}
