/// Transformă textul recunoscut dintr-o poză (OCR) în activități de calendar.
///
/// Fără AI: doar reguli. Înțelege:
///  • liste („Luni 08:00-10:00 Matematică”, „Monday 9-11 Physics”);
///  • tabele cu zilele pe coloane sau pe rânduri, cu orele pe margine sau în celule;
///  • programe de ture cu date („12.12 09:40-17:00”).
///
/// E cod pur Dart (fără Flutter), ca să poată fi testat automat.
library;

/// Un rând de text recunoscut, cu poziția lui în poză (pixeli).
class OcrLine {
  final String text;
  final double left, top, right, bottom;
  const OcrLine(this.text, this.left, this.top, this.right, this.bottom);

  double get cx => (left + right) / 2;
  double get cy => (top + bottom) / 2;
  double get height => bottom - top;

  @override
  String toString() => 'OcrLine("$text" @ ${cx.round()},${cy.round()})';
}

enum ParseMode {
  /// Detectează singur formatul.
  auto,

  /// Orar de facultate / școală (recurent, pe zile ale săptămânii).
  timetable,

  /// Program de ture (de obicei cu date).
  shifts,
}

/// O activitate găsită în poză, gata de confirmat de utilizator.
class ParsedItem {
  String title;

  /// 1 = luni … 7 = duminică (pentru activități recurente).
  int weekday;

  /// Data, pentru activități o singură dată (ex. o tură pe 12.12).
  DateTime? date;
  int startMin;
  int endMin;

  /// 0 = în fiecare săptămână, 1 = săptămâni pare, 2 = impare.
  int parity;
  String category;
  bool include;

  ParsedItem({
    required this.title,
    this.weekday = 0,
    this.date,
    required this.startMin,
    required this.endMin,
    this.parity = 0,
    this.category = 'altele',
    this.include = true,
  });

  bool get recurring => date == null;

  String get _key =>
      '${date?.toIso8601String() ?? weekday}|$startMin|$endMin|${title.toLowerCase()}|$parity';

  @override
  String toString() =>
      'ParsedItem($title, ${date ?? 'zi $weekday'}, $startMin-$endMin, p$parity, $category)';
}

class _Time {
  final int start;
  final int end;
  final int from; // poziția în text
  final int to;
  const _Time(this.start, this.end, this.from, this.to);
}

class ScheduleParser {
  // ---------------- Normalizare ----------------

  static const _diacritics = {
    'ă': 'a', 'â': 'a', 'î': 'i', 'ș': 's', 'ş': 's', 'ț': 't', 'ţ': 't',
    'Ă': 'a', 'Â': 'a', 'Î': 'i', 'Ș': 's', 'Ş': 's', 'Ț': 't', 'Ţ': 't',
  };

  static String norm(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      b.write(_diacritics[ch] ?? ch.toLowerCase());
    }
    return b.toString();
  }

  // ---------------- Zile ----------------

  static const _fullDays = {
    'luni': 1, 'marti': 2, 'miercuri': 3, 'joi': 4, 'vineri': 5, 'sambata': 6, 'duminica': 7,
    'monday': 1, 'tuesday': 2, 'wednesday': 3, 'thursday': 4, 'friday': 5,
    'saturday': 6, 'sunday': 7,
  };

  /// Prescurtări acceptate doar când sunt singure în celulă (antet de tabel)
  /// sau la începutul rândului, urmate de o dată / oră.
  static const _shortDays = {
    'lu': 1, 'lun': 1, 'ma': 2, 'mar': 2, 'mi': 3, 'mie': 3, 'mier': 3, 'jo': 4,
    'vi': 5, 'vin': 5, 'sa': 6, 'sam': 6, 'sb': 6, 'du': 7, 'dum': 7,
    'mon': 1, 'tue': 2, 'tues': 2, 'wed': 3, 'thu': 4, 'thur': 4, 'thurs': 4,
    'fri': 5, 'sat': 6, 'sun': 7, 'l': 1, 'j': 4, 'v': 5, 's': 6, 'd': 7,
  };

  static final _word = RegExp(r'[a-z]+');

  /// Ziua menționată în text (nume complet oriunde, prescurtare doar la început).
  static int? dayIn(String text) {
    final n = norm(text);
    for (final m in _word.allMatches(n)) {
      final d = _fullDays[m.group(0)];
      if (d != null) return d;
    }
    final first = RegExp(r'^\s*([a-z]+)\.?(?=[\s\d,:]|$)').firstMatch(n);
    if (first != null) {
      final w = first.group(1)!;
      final rest = n.substring(first.end).trim();
      final restLooksLikeDateOrTime =
          rest.isEmpty || RegExp(r'^[\d,]').hasMatch(rest);
      if (w.length >= 2 && restLooksLikeDateOrTime && _shortDays.containsKey(w)) {
        return _shortDays[w];
      }
    }
    return null;
  }

  /// Rândul e doar un nume de zi (antet de tabel)?
  static int? headerDay(String text) {
    final n = norm(text).replaceAll(RegExp(r'[^a-z ]'), ' ').trim();
    if (n.isEmpty) return null;
    final words = n.split(RegExp(r'\s+'));
    if (words.length > 2) return null;
    final d = _fullDays[words.first] ?? (words.length == 1 ? _shortDays[words.first] : null);
    return d;
  }

  // ---------------- Ore ----------------

  static final _range = RegExp(
      r'(?<![\d.:/])([01]?\d|2[0-3])(?:[:.h]([0-5]\d))?\s*(?:-|–|—|_|to|pana la|până la)\s*([01]?\d|2[0-4])(?:[:.h]([0-5]\d))?(?![\d/])');

  static final _single = RegExp(r'^\s*([01]?\d|2[0-3])[:.]([0-5]\d)\s*$');

  static List<_Time> times(String text) {
    final out = <_Time>[];
    for (final m in _range.allMatches(norm(text))) {
      final h1 = int.parse(m.group(1)!);
      final m1 = int.tryParse(m.group(2) ?? '') ?? 0;
      final h2 = int.parse(m.group(3)!);
      final m2 = int.tryParse(m.group(4) ?? '') ?? 0;
      final s = h1 * 60 + m1;
      var e = h2 * 60 + m2;
      if (e == s) continue;
      final noMinutes = m.group(2) == null && m.group(4) == null;
      if (noMinutes && (h1 < 6 || h2 < 6 && h2 > h1)) continue;
      // „12.12-13.12” e un interval de date, nu de ore: îl ignorăm dacă ambele
      // părți au „minute” peste 12 și arată a zi.lună. (Rar; ex. 12.12-14.12.)
      if (e < s && e + 24 * 60 - s > 16 * 60) continue;
      if (e < s) e += 24 * 60; // tură de noapte
      out.add(_Time(s, e, m.start, m.end));
    }
    return out;
  }

  // ---------------- Date ----------------

  static final _date = RegExp(r'(?<![\d:])(\d{1,2})[./](\d{1,2})(?:[./](\d{2,4}))?(?![\d:])');

  static DateTime? dateIn(String text, DateTime now) {
    // Orele au fost deja scoase din text înainte de apel.
    final m = _date.firstMatch(text);
    if (m == null) return null;
    final d = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    if (d < 1 || d > 31 || mo < 1 || mo > 12) return null;
    var y = int.tryParse(m.group(3) ?? '');
    if (y != null && y < 100) y += 2000;
    if (y == null) {
      y = now.year;
      // Ex. în decembrie, „05.01” înseamnă ianuarie anul viitor.
      if (mo < now.month - 2) y++;
    }
    return DateTime(y, mo, d);
  }

  // ---------------- Paritate și categorie ----------------

  static int parityIn(String text) {
    final n = norm(text);
    if (RegExp(r'\b(impar[ae]?|odd)\b').hasMatch(n)) return 2;
    if (RegExp(r'\b(par[ae]?|even)\b').hasMatch(n)) return 1;
    return 0;
  }

  static String _stripParity(String text) => text
      .replaceAll(
          RegExp(r'\(?\b(s[ăa]pt(ămâna|amana)?\.?\s*)?(impar[ăae]?|par[ăae]?|odd|even)(\s*weeks?)?\b\)?',
              caseSensitive: false),
          ' ')
      .trim();

  static String categoryFor(String text, ParseMode mode) {
    final n = norm(text);
    if (RegExp(r'\b(tura|ture|schimb|shift|munca|job|work)\b').hasMatch(n)) return 'job';
    if (RegExp(r'\b(curs|seminar|sem|lab|laborator|proiect|pr|lecture|class|tutorial|course)\b')
        .hasMatch(n)) {
      return 'master';
    }
    switch (mode) {
      case ParseMode.shifts:
        return 'job';
      case ParseMode.timetable:
        return 'master';
      case ParseMode.auto:
        return 'altele';
    }
  }

  // ---------------- Curățarea titlului ----------------

  static String cleanTitle(String text) {
    var t = text;
    t = t.replaceAll(_range, ' ');
    // Orele rămase („08:00”), datele și numele zilelor.
    t = t.replaceAll(RegExp(r'(?<!\d)([01]?\d|2[0-3])[:.]([0-5]\d)(?!\d)'), ' ');
    t = t.replaceAll(_date, ' ');
    final words = t.split(RegExp(r'\s+')).where((w) {
      final n = norm(w).replaceAll(RegExp(r'[^a-z]'), '');
      if (n.isEmpty) return w.replaceAll(RegExp(r'[\s\-–—|:,.;/]'), '').isNotEmpty;
      return !_fullDays.containsKey(n);
    }).toList();
    t = words.join(' ');
    // Prescurtare de zi rămasă la început („Lu ”, „Mon ”).
    final first = RegExp(r'^([A-Za-zĂÂÎȘȚăâîșț]+)\.?\s+').firstMatch(t);
    if (first != null && _shortDays.containsKey(norm(first.group(1)!)) && first.group(1)!.length <= 4) {
      t = t.substring(first.end);
    }
    t = _stripParity(t);
    t = t.replaceAll(RegExp(r'^[\s\-–—|:,.;/]+|[\s\-–—|:,.;/]+$'), '');
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // ---------------- Analiza principală ----------------

  static List<ParsedItem> parse(List<OcrLine> lines,
      {ParseMode mode = ParseMode.auto, DateTime? now, String? defaultTitle}) {
    now ??= DateTime.now();
    final items = <ParsedItem>[];
    final used = <int>{};
    defaultTitle ??= mode == ParseMode.shifts ? 'Tură' : 'Activitate';

    ParsedItem make(String rawTitle, int start, int end,
        {int weekday = 0, DateTime? date, String context = ''}) {
      final all = '$rawTitle $context';
      var title = cleanTitle(rawTitle);
      if (title.isEmpty) title = defaultTitle!;
      return ParsedItem(
        title: title,
        weekday: weekday,
        date: date,
        startMin: start,
        endMin: end,
        parity: parityIn(all),
        category: categoryFor(all, mode),
      );
    }

    // 1) Rânduri complete: zi sau dată + interval orar pe același rând.
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final ts = times(l.text);
      if (ts.isEmpty) continue;
      var rest = l.text;
      for (final t in ts.reversed) {
        rest = rest.replaceRange(
            t.from.clamp(0, rest.length), t.to.clamp(0, rest.length), ' ');
      }
      final date = dateIn(rest, now);
      final day = dayIn(l.text);
      if (date == null && day == null) continue;
      for (final t in ts) {
        items.add(make(l.text, t.start, t.end,
            weekday: date == null ? day! : 0, date: date));
      }
      used.add(i);
    }

    // 2) Tabel: anteturi cu zilele săptămânii.
    final headers = <int, OcrLine>{}; // index rând → linie
    final headerDays = <int, int>{}; // index rând → zi
    for (var i = 0; i < lines.length; i++) {
      if (used.contains(i)) continue;
      final d = headerDay(lines[i].text);
      if (d != null) {
        headers[i] = lines[i];
        headerDays[i] = d;
      }
    }
    if (headers.length >= 2) {
      final hs = headers.values.toList();
      double spread(Iterable<double> v) {
        final l = v.toList()..sort();
        return l.last - l.first;
      }

      final columns = spread(hs.map((h) => h.cx)) >= spread(hs.map((h) => h.cy));
      used.addAll(headers.keys);
      items.addAll(_table(lines, used, headers, headerDays, columns, make));
    }

    // 3) Program de ture cu date pe un rând și ora pe rândul de dedesubt.
    for (var i = 0; i < lines.length; i++) {
      if (used.contains(i)) continue;
      final date = times(lines[i].text).isEmpty ? dateIn(lines[i].text, now) : null;
      if (date == null) continue;
      // Caută cel mai apropiat rând cu oră, imediat sub sau în dreapta.
      int? best;
      double bestD = double.infinity;
      for (var j = 0; j < lines.length; j++) {
        if (used.contains(j) || j == i) continue;
        if (times(lines[j].text).isEmpty) continue;
        final dx = (lines[j].cx - lines[i].cx).abs();
        final dy = lines[j].cy - lines[i].cy;
        final below = dy > 0 && dy < lines[i].height * 3 && dx < 120;
        final right = dy.abs() < lines[i].height && lines[j].left >= lines[i].right - 5;
        if (!below && !right) continue;
        final dist = dx + dy.abs();
        if (dist < bestD) {
          bestD = dist;
          best = j;
        }
      }
      if (best == null) continue;
      for (final t in times(lines[best].text)) {
        items.add(make('${lines[i].text} ${lines[best].text}', t.start, t.end, date: date));
      }
      used
        ..add(i)
        ..add(best);
    }

    // Fără dubluri, în ordine.
    final seen = <String>{};
    final out = <ParsedItem>[];
    for (final it in items) {
      if (seen.add(it._key)) out.add(it);
    }
    out.sort((a, b) {
      final ka = a.date?.millisecondsSinceEpoch ?? a.weekday;
      final kb = b.date?.millisecondsSinceEpoch ?? b.weekday;
      final c = ka.compareTo(kb);
      return c != 0 ? c : a.startMin.compareTo(b.startMin);
    });
    return out;
  }

  /// Tabel cu zilele pe coloane (columns = true) sau pe rânduri.
  static List<ParsedItem> _table(
    List<OcrLine> lines,
    Set<int> used,
    Map<int, OcrLine> headers,
    Map<int, int> headerDays,
    bool columns,
    ParsedItem Function(String, int, int, {int weekday, DateTime? date, String context}) make,
  ) {
    final out = <ParsedItem>[];
    // Coordonata „de-a lungul zilelor” și cea „de-a lungul orelor”.
    double along(OcrLine l) => columns ? l.cx : l.cy;
    double across(OcrLine l) => columns ? l.cy : l.cx;

    final hdr = headers.entries.toList()
      ..sort((a, b) => along(a.value).compareTo(along(b.value)));
    final firstHeaderAlong = along(hdr.first.value) -
        (columns ? (hdr.first.value.right - hdr.first.value.left) : hdr.first.value.height);
    final headerAcross = hdr.map((e) => across(e.value)).reduce((a, b) => a + b) / hdr.length;
    final gap = hdr.length > 1
        ? (along(hdr.last.value) - along(hdr.first.value)) / (hdr.length - 1)
        : 200.0;

    int dayFor(OcrLine l) {
      var best = hdr.first;
      var bestD = double.infinity;
      for (final h in hdr) {
        final d = (along(l) - along(h.value)).abs();
        if (d < bestD) {
          bestD = d;
          best = h;
        }
      }
      return bestD <= gap * 0.75 ? headerDays[best.key]! : 0;
    }

    // Etichetele de oră de pe margine (stânga la coloane, sus la rânduri).
    final labels = <(double, int, int)>[]; // (poziție, start, end)
    final labelIdx = <int>{};
    final labelAlong = <double>[];
    for (var i = 0; i < lines.length; i++) {
      if (used.contains(i)) continue;
      final l = lines[i];
      if (along(l) >= firstHeaderAlong) continue;
      final ts = times(l.text);
      if (ts.isNotEmpty) {
        labels.add((across(l), ts.first.start, ts.first.end));
        labelIdx.add(i);
        labelAlong.add(along(l));
      } else {
        final s = _single.firstMatch(norm(l.text));
        if (s != null) {
          labels.add((across(l), int.parse(s.group(1)!) * 60 + int.parse(s.group(2)!), -1));
          labelIdx.add(i);
          labelAlong.add(along(l));
        }
      }
    }
    labels.sort((a, b) => a.$1.compareTo(b.$1));
    // Etichetele cu o singură oră se termină unde începe următoarea.
    for (var k = 0; k < labels.length; k++) {
      if (labels[k].$3 == -1) {
        final next = k + 1 < labels.length ? labels[k + 1].$2 : labels[k].$2 + 60;
        labels[k] = (labels[k].$1, labels[k].$2, next > labels[k].$2 ? next : labels[k].$2 + 60);
      }
    }
    used.addAll(labelIdx);

    if (columns && labels.length >= 2) {
      final blocks = _blocks(lines, used, hdr, headerDays, headerAcross, labels,
          labelAlong.reduce((a, b) => a + b) / labelAlong.length, dayFor, make);
      if (blocks.isNotEmpty) return blocks;
    }

    // Celule: (zi, start, end) → texte.
    final cells = <String, (int, int, int, List<String>)>{};
    void addCell(int day, int s, int e, String text) {
      final k = '$day|$s|$e';
      cells.putIfAbsent(k, () => (day, s, e, <String>[])).$4.add(text);
    }

    // a) Ore scrise în celule: textul de sub oră (până la următoarea oră) e titlul.
    final inCell = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (used.contains(i)) continue;
      if (across(lines[i]) <= headerAcross) continue;
      if (times(lines[i].text).isNotEmpty && dayFor(lines[i]) != 0) inCell.add(i);
    }
    for (final i in inCell) {
      final l = lines[i];
      final day = dayFor(l);
      final t = times(l.text).first;
      var title = cleanTitle(l.text);
      if (title.isEmpty) {
        // Titlul e pe rândurile următoare din aceeași zi.
        final parts = <String>[];
        final nextTimeAcross = inCell
            .where((j) => j != i && dayFor(lines[j]) == day && across(lines[j]) > across(l))
            .map((j) => across(lines[j]))
            .fold<double>(double.infinity, (a, b) => b < a ? b : a);
        final below = <int>[];
        for (var j = 0; j < lines.length; j++) {
          if (used.contains(j) || inCell.contains(j)) continue;
          final o = lines[j];
          if (dayFor(o) != day) continue;
          if (across(o) <= across(l) || across(o) >= nextTimeAcross) continue;
          if (across(o) - across(l) > l.height * 6) continue;
          below.add(j);
        }
        below.sort((a, b) => across(lines[a]).compareTo(across(lines[b])));
        for (final j in below) {
          parts.add(lines[j].text);
          used.add(j);
        }
        title = parts.join(' · ');
      }
      addCell(day, t.start, t.end, title.isEmpty ? l.text : title);
      used.add(i);
    }

    // b) Text în celule, cu orele pe margine.
    if (labels.isNotEmpty) {
      for (var i = 0; i < lines.length; i++) {
        if (used.contains(i)) continue;
        final l = lines[i];
        if (across(l) <= headerAcross) continue;
        final day = dayFor(l);
        if (day == 0) continue;
        if (cleanTitle(l.text).isEmpty) continue;
        // Eticheta al cărei rând conține textul (ultima care începe deasupra lui).
        (double, int, int)? row;
        for (final lb in labels) {
          if (lb.$1 <= across(l) + l.height * 0.8) row = lb;
        }
        row ??= labels.first;
        addCell(day, row.$2, row.$3, l.text);
        used.add(i);
      }
    }

    for (final c in cells.values) {
      final (day, s, e, texts) = c;
      final joined = texts.join(' · ');
      final it = make(joined, s, e, weekday: day);
      out.add(it);
    }
    return out;
  }

  static final _typeRe = RegExp(
      r'(^|[\s·•.,|/-])(curs|sem|seminar|lab|laborator|pr|proiect|lecture|tutorial|seminar)($|[\s·•.,|/-])');
  static final _markerRe = RegExp(r'^[\s(\[]*(impar[ae]?|par[ae]?|odd|even)[\s)\].:]*$');

  /// Orare de facultate cu blocuri colorate (ex. USV): orele sunt pe margine din oră în oră,
  /// o activitate ocupă mai multe rânduri și începe cu un rând de tipul „SDR · curs · D Amf. RR”,
  /// iar o celulă poate fi împărțită în IMPAR (sus) și PAR (jos) pentru același interval.
  /// Corectează și înclinarea pozei (făcute din unghi).
  static List<ParsedItem> _blocks(
    List<OcrLine> lines,
    Set<int> used,
    List<MapEntry<int, OcrLine>> hdr,
    Map<int, int> headerDays,
    double headerAcross,
    List<(double, int, int)> labels,
    double labelX,
    int Function(OcrLine) dayFor,
    ParsedItem Function(String, int, int, {int weekday, DateTime? date, String context}) make,
  ) {
    // Înclinarea: cât „coboară” rândurile de la stânga la dreapta (după anteturile zilelor).
    final h0 = hdr.first.value, h1 = hdr.last.value;
    final slope = (h1.cx - h0.cx).abs() < 1 ? 0.0 : (h1.cy - h0.cy) / (h1.cx - h0.cx);
    double y(OcrLine l) => l.cy - slope * (l.cx - labelX);

    final step = (labels.last.$1 - labels.first.$1) / (labels.length - 1);
    double minuteAt(double yy) {
      if (yy <= labels.first.$1) {
        return labels.first.$2 + (yy - labels.first.$1) / step * 60;
      }
      for (var k = 0; k + 1 < labels.length; k++) {
        final a = labels[k], b = labels[k + 1];
        if (yy < b.$1) return a.$2 + (yy - a.$1) / (b.$1 - a.$1) * (b.$2 - a.$2);
      }
      return labels.last.$2 + (yy - labels.last.$1) / step * 60;
    }

    int snap(double m) {
      var best = labels.first.$2;
      for (final l in labels) {
        if (l.$2 <= m + 10) best = l.$2;
      }
      return best;
    }

    // Sub ultimul rând (ultima oră + o oră) e legenda, nu orarul.
    final bottom = labels.last.$1 + step * 1.15;
    final cand = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (used.contains(i)) continue;
      final l = lines[i];
      if (l.cy <= headerAcross) continue;
      if (y(l) > bottom) continue; // legenda de sub tabel
      final nt = norm(l.text).trim();
      if (nt.contains('saptamanile')) continue;
      if (const {'seminar', 'laborator', 'curs', 'proiect', 'lab', 'sem', 'pr'}.contains(nt)) continue;
      if (dayFor(l) == 0) continue;
      cand.add(i);
    }
    final startCount = cand.where((i) => _typeRe.hasMatch(norm(lines[i].text))).length;
    if (startCount < 2) return [];

    final out = <ParsedItem>[];
    final gaps = <int>[];
    final perDay = <int, List<(int, String, int)>>{}; // zi → (start, text, paritate)
    for (final day in {for (final i in cand) dayFor(lines[i])}) {
      final ls = cand.where((i) => dayFor(lines[i]) == day).toList()
        ..sort((a, b) => y(lines[a]).compareTo(y(lines[b])));
      final entries = <({double y, List<String> texts, int parity, double h})>[];
      final markers = <(double, int)>[];
      for (final i in ls) {
        final l = lines[i];
        final n = norm(l.text);
        final mk = _markerRe.firstMatch(n);
        if (mk != null) {
          final w = mk.group(1)!;
          markers.add((y(l), w.startsWith('impar') || w == 'odd' ? 2 : 1));
          used.add(i);
          continue;
        }
        if (_typeRe.hasMatch(n)) {
          entries.add((y: y(l), texts: [l.text], parity: 0, h: l.height));
          used.add(i);
        } else if (entries.isNotEmpty && y(l) - entries.last.y < entries.last.h * 4) {
          entries.last.texts.add(l.text);
          used.add(i);
        }
      }
      // Fiecare IMPAR / PAR merge la activitatea care începe imediat sub el.
      final parity = List<int>.filled(entries.length, 0);
      for (final (my, par) in markers) {
        var best = -1;
        var bestD = double.infinity;
        for (var k = 0; k < entries.length; k++) {
          final d = entries[k].y - my;
          if (d < -entries[k].h || d > entries[k].h * 3) continue;
          if (d.abs() < bestD) {
            bestD = d.abs();
            best = k;
          }
        }
        if (best >= 0) parity[best] = par;
      }
      final list = <(int, String, int)>[];
      for (var k = 0; k < entries.length; k++) {
        final text = entries[k].texts.join(' · ');
        var start = snap(minuteAt(entries[k].y));
        final par = parity[k] != 0 ? parity[k] : parityIn(text);
        // Jumătatea PAR a unei celule împărțite are același interval ca jumătatea IMPAR.
        if (list.isNotEmpty) {
          final prev = list.last;
          if (par != 0 && prev.$3 != 0 && par != prev.$3 && start - prev.$1 <= 90) {
            start = prev.$1;
          }
        }
        list.add((start, text, par));
      }
      perDay[day] = list;
      final sts = list.map((e) => e.$1).toSet().toList()..sort();
      for (var k = 0; k + 1 < sts.length; k++) {
        final g = sts[k + 1] - sts[k];
        if (g > 0 && g <= 240) gaps.add(g);
      }
    }
    gaps.sort();
    final defDur = gaps.isEmpty ? 120 : gaps[gaps.length ~/ 2];

    perDay.forEach((day, list) {
      final sts = list.map((e) => e.$1).toSet().toList()..sort();
      for (final (start, text, par) in list) {
        final next = sts.where((s) => s > start).fold<int?>(null, (a, b) => a == null || b < a ? b : a);
        final end = next != null && next - start <= 240 ? next : start + defDur;
        final it = make(text, start, end, weekday: day);
        if (par != 0) it.parity = par;
        out.add(it);
      }
    });
    return out;
  }
}
