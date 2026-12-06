import 'package:flutter_test/flutter_test.dart';
import 'package:organizator/agenda.dart';
import 'package:organizator/models.dart';
import 'package:organizator/stats.dart';

Event ev(String t, DateTime s, int minutes, {String cat = 'altele', int? rule}) =>
    Event(title: t, start: s, end: s.add(Duration(minutes: minutes)), category: cat, ruleId: rule);

void main() {
  test('reuniunea intervalelor numără suprapunerile o singură dată', () {
    expect(Stats.unionLength([(0, 60), (30, 90), (120, 180)]), 150);
    expect(Stats.unionLength([]), 0);
  });

  test('timp liber, ocupat, categorii și zile', () {
    final mon = DateTime(2026, 12, 7); // luni
    final evs = [
      ev('Muncă', mon.add(const Duration(hours: 9)), 8 * 60, cat: 'job'),
      ev('Curs', mon.add(const Duration(hours: 18)), 2 * 60, cat: 'master'),
      ev('Tură weekend', DateTime(2026, 12, 12, 10), 12 * 60, cat: 'job'),
    ];
    final r = Stats.compute(evs, mon, DateTime(2026, 12, 14), awakeFrom: 7 * 60, awakeTo: 23 * 60);
    expect(r.days, 7);
    expect(r.cat('job'), 20 * 60);
    expect(r.cat('master'), 120);
    expect(r.busy, 22 * 60);
    expect(r.awake, 7 * 16 * 60);
    expect(r.free, 7 * 16 * 60 - 22 * 60);
    expect(r.weekendWork, 12 * 60);
    expect(r.busiestWeekday, 6); // sâmbătă: 12 h
    expect(r.conflicts, 0);
  });

  test('conflicte: suprapuneri reale, nu aparițiile aceleiași reguli', () {
    final d = DateTime(2026, 12, 7, 10);
    final evs = [
      ev('A', d, 120),
      ev('B', d.add(const Duration(hours: 1)), 60),
      ev('C', d.add(const Duration(hours: 3)), 60),
      ev('R1', d.add(const Duration(hours: 5)), 60, rule: 1),
      ev('R1', d.add(const Duration(hours: 5, minutes: 30)), 60, rule: 1),
    ];
    final c = Agenda.allConflicts(evs);
    expect(c.length, 1);
    expect(c.first.$1.title, 'A');
    expect(c.first.$2.title, 'B');
  });

  test('formatare durate', () {
    expect(Stats.fmt(45), '45 min');
    expect(Stats.fmt(120), '2 h');
    expect(Stats.fmt(150), '2 h 30 min');
  });
}
