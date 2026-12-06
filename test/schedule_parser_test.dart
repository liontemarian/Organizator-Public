import 'package:flutter_test/flutter_test.dart';
import 'package:organizator/ocr/schedule_parser.dart';

OcrLine line(String t, double x, double y, {double w = 80, double h = 20}) =>
    OcrLine(t, x - w / 2, y - h / 2, x + w / 2, y + h / 2);

void main() {
  final now = DateTime(2026, 12, 6);
  usvTests();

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

/// Orarul USV din poză (didactic.usv.ro), cu pozițiile aproximative ale textului
/// și poza făcută ușor înclinat (rândurile coboară spre dreapta).
List<OcrLine> usvTimetable() {
  OcrLine at(String t, double x, double y, {double w = 200}) {
    final yy = y + (x - 465) * 0.037; // înclinarea pozei
    return OcrLine(t, x - w / 2, yy - 11, x + w / 2, yy + 11);
  }

  final hours = ['08:00', '09:00', '10:00', '11:00', '12:00', '13:00', '14:00', '15:00', '16:00',
    '17:00', '18:00', '19:00'];
  final ys = <double>[359, 419, 479, 539, 597, 656, 714, 771, 829, 923, 1016, 1097];
  return [
    OcrLine('Semestrul I · Săptămână pară (10)', 495, 104, 770, 126),
    at('Ora', 472, 316, w: 40),
    at('Luni', 661, 316, w: 50),
    at('Marți', 980, 316, w: 60),
    at('Miercuri', 1296, 316, w: 90),
    at('Joi', 1610, 316, w: 40),
    at('Vineri', 1928, 316, w: 70),
    for (var k = 0; k < hours.length; k++) at(hours[k], 465, ys[k], w: 60),
    // Luni
    at('ConsO · sem', 661, 741),
    at('Bujorean E.', 661, 766),
    at('IMPAR', 780, 832, w: 50),
    at('SDR · curs · D Amf. RR', 661, 851),
    at('Zagan I.', 661, 876),
    at('PAR', 790, 907, w: 30),
    at('ADIV · curs · C302', 661, 929),
    at('Filote C.', 661, 953),
    at('+SC', 661, 977, w: 40),
    at('IMPAR', 780, 1019, w: 50),
    at('NACRC · lab · C304', 661, 1040),
    at('Balan D.', 661, 1064),
    at('PAR', 790, 1092, w: 30),
    at('SDR · lab · D205', 661, 1113),
    at('Tanase C.', 661, 1137),
    // Marți
    at('NACRC · curs · C407', 966, 882),
    at('Potorac A.', 966, 906),
    at('+SC', 966, 930, w: 40),
    at('IMPAR', 1085, 1019, w: 50),
    at('MPPC · sem · C407', 966, 1040),
    at('Diaconu A.', 966, 1064),
    at('PAR', 1092, 1092, w: 30),
    at('MFSW · lab · C301', 966, 1113),
    at('Mutescu P.', 966, 1137),
    // Miercuri
    at('MPPC · curs · D011', 1275, 882),
    at('Dimian M.', 1275, 906),
    at('+SC', 1275, 930, w: 40),
    // Joi
    at('IMPAR', 1690, 1019, w: 50),
    at('PDIIL · pr · C004', 1570, 1040),
    at('Fechet R.', 1570, 1064),
    at('PAR', 1695, 1092, w: 30),
    at('ADIV · lab · C305', 1570, 1113),
    at('Chiuchisan I.', 1570, 1137),
    // Vineri
    at('MFSW · curs · D Amf. RR', 1885, 882),
    at('Petrariu A.', 1885, 906),
    at('+SC', 1885, 930, w: 40),
    // Legenda de sub tabel
    at('seminar', 500, 1192, w: 80),
    at('laborator', 625, 1192, w: 90),
    at('curs', 730, 1192, w: 50),
    at('proiect', 830, 1192, w: 80),
    at('IMPAR / PAR doar în săptămânile impare / pare', 1340, 1192, w: 380),
    at('S 1-7 doar în săptămânile 1-7', 1690, 1192, w: 260),
  ];
}

void usvTests() {
  test('orar USV: blocuri de 2 ore, celule IMPAR / PAR, fără legendă', () {
    final r = ScheduleParser.parse(usvTimetable(), mode: ParseMode.timetable, now: DateTime(2026, 12, 6));
    String fmt(ParsedItem i) =>
        '${i.weekday} ${i.startMin ~/ 60}-${i.endMin ~/ 60} p${i.parity} ${i.title.split(' ').first}';
    final got = r.map(fmt).toSet();
    expect(got, {
      '1 14-16 p0 ConsO',
      '1 16-18 p2 SDR',
      '1 16-18 p1 ADIV',
      '1 18-20 p2 NACRC',
      '1 18-20 p1 SDR',
      '2 16-18 p0 NACRC',
      '2 18-20 p2 MPPC',
      '2 18-20 p1 MFSW',
      '3 16-18 p0 MPPC',
      '4 18-20 p2 PDIIL',
      '4 18-20 p1 ADIV',
      '5 16-18 p0 MFSW',
    });
    final nacrc = r.firstWhere((i) => i.weekday == 2 && i.startMin == 16 * 60);
    expect(nacrc.title.contains('Potorac'), isTrue);
    expect(r.every((i) => i.category == 'master'), isTrue);
  });
}
