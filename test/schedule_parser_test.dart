import 'package:flutter_test/flutter_test.dart';
import 'package:organizator/ocr/schedule_parser.dart';

OcrLine line(String t, double x, double y, {double w = 80, double h = 20}) =>
    OcrLine(t, x - w / 2, y - h / 2, x + w / 2, y + h / 2);

void main() {
  final now = DateTime(2026, 12, 6);

  test('listă: zi + oră + materie pe același rând (RO și EN)', () {
    final r = ScheduleParser.parse([
      line('Luni 08:00-10:00 Matematică curs', 200, 10, w: 300),
      line('Marți 10-12 Fizică laborator (impar)', 200, 40, w: 300),
      line('Wednesday 14:00 – 16:00 Physics lab even', 200, 70, w: 300),
    ], now: now);
    expect(r.length, 3);
    expect(r[0].weekday, 1);
    expect(r[0].startMin, 8 * 60);
    expect(r[0].endMin, 10 * 60);
    expect(r[0].title, 'Matematică curs');
    expect(r[0].category, 'master');
    expect(r[1].weekday, 2);
    expect(r[1].parity, 2);
    expect(r[1].title.toLowerCase().contains('impar'), isFalse);
    expect(r[2].weekday, 3);
    expect(r[2].parity, 1);
    expect(r[2].startMin, 14 * 60);
  });

  test('tabel: zile pe coloane, ore pe margine', () {
    final r = ScheduleParser.parse([
      line('Luni', 200, 50),
      line('Marți', 400, 50),
      line('Miercuri', 600, 50),
      line('8-10', 50, 100, w: 40),
      line('10-12', 50, 200, w: 40),
      line('Analiză', 200, 105),
      line('Curs Sala A1', 200, 125),
      line('Fizică impar', 400, 205),
      line('Engleză', 600, 110),
    ], mode: ParseMode.timetable, now: now);
    expect(r.length, 3);
    final mon = r.firstWhere((x) => x.weekday == 1);
    expect(mon.startMin, 8 * 60);
    expect(mon.endMin, 10 * 60);
    expect(mon.title.contains('Analiză'), isTrue);
    expect(mon.title.contains('Sala A1'), isTrue);
    final tue = r.firstWhere((x) => x.weekday == 2);
    expect(tue.startMin, 10 * 60);
    expect(tue.parity, 2);
    final wed = r.firstWhere((x) => x.weekday == 3);
    expect(wed.startMin, 8 * 60);
  });

  test('tabel: ora în celulă, titlul dedesubt', () {
    final r = ScheduleParser.parse([
      line('Mon', 200, 50),
      line('Tue', 400, 50),
      line('08:00-10:00', 200, 100),
      line('Maths', 200, 120),
      line('12:00-14:00', 200, 200),
      line('English', 200, 220),
      line('09:00-11:00 History', 400, 100, w: 150),
    ], now: now);
    expect(r.length, 3);
    expect(r[0].title, 'Maths');
    expect(r[0].weekday, 1);
    expect(r.any((x) => x.title == 'English' && x.startMin == 12 * 60), isTrue);
    expect(r.any((x) => x.weekday == 2 && x.title == 'History'), isTrue);
  });

  test('ture cu date', () {
    final r = ScheduleParser.parse([
      line('12.12 09:40-17:00', 100, 10, w: 200),
      line('13.12.2026 10-22', 100, 40, w: 200),
      line('Lu 05.01 09:40 - 17:00 Tura 1', 100, 70, w: 250),
    ], mode: ParseMode.shifts, now: now);
    expect(r.length, 3);
    expect(r[0].date, DateTime(2026, 12, 12));
    expect(r[0].startMin, 9 * 60 + 40);
    expect(r[0].category, 'job');
    expect(r[0].title, 'Tură');
    expect(r[1].date, DateTime(2026, 12, 13));
    expect(r[1].endMin, 22 * 60);
    expect(r[2].date, DateTime(2027, 1, 5)); // ianuarie → anul următor
    expect(r[2].recurring, isFalse);
  });

  test('ture: data deasupra orei', () {
    final r = ScheduleParser.parse([
      line('15.12', 100, 10),
      line('10:00-22:00', 100, 32),
      line('16.12', 300, 10),
      line('09:40-17:00', 300, 32),
    ], mode: ParseMode.shifts, now: now);
    expect(r.length, 2);
    expect(r[0].date, DateTime(2026, 12, 15));
    expect(r[0].startMin, 600);
    expect(r[1].date, DateTime(2026, 12, 16));
  });

  test('tură de noapte trece peste miezul nopții', () {
    final r = ScheduleParser.parse([line('Vineri 22:00-06:00 Tură', 100, 10, w: 200)], now: now);
    expect(r.single.startMin, 22 * 60);
    expect(r.single.endMin, 30 * 60);
    expect(r.single.category, 'job');
  });

  test('fără zi sau dată → nimic inventat', () {
    final r = ScheduleParser.parse([line('Text oarecare 8-10', 100, 10, w: 200)], now: now);
    expect(r, isEmpty);
  });
}
