import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'net.dart';

class ProposedEvent {
  final Event event;
  final bool attachPhoto;
  ProposedEvent(this.event, this.attachPhoto);
}

class EmailSnippet {
  final String from;
  final String subject;
  final DateTime? date;
  final String body;
  EmailSnippet(this.from, this.subject, this.date, this.body);
}

class GeminiResult {
  final String reply;
  final List<ProposedEvent> events;
  /// Notițe propuse + dacă trebuie atașate pozele trimise.
  final List<(Note, bool)> notes;

  /// Program recurent propus (ex. orar de facultate dintr-o poză).
  final List<Rule> rules;

  /// Paritatea săptămânii curente, dacă utilizatorul a spus-o (true = pară).
  final bool? thisWeekEven;
  final List<int> deleteEvents;
  final List<int> deleteRules;

  /// Modificări la evenimente existente: {id, title?, date?, start?, end?, ...}.
  final List<Map<String, dynamic>> updateEvents;

  /// Zile sărite din program: (id regulă, zile yyyy-MM-dd).
  final List<(int, List<String>)> skipRuleDates;
  GeminiResult(this.reply, this.events,
      {this.notes = const [],
      this.rules = const [],
      this.thisWeekEven,
      this.deleteEvents = const [],
      this.deleteRules = const [],
      this.updateEvents = const [],
      this.skipRuleDates = const []});
}

class HistoryTurn {
  final bool user;
  final String text;
  HistoryTurn(this.user, this.text);
}

class _ModelUnavailable implements Exception {
  final String message;
  _ModelUnavailable(this.message);
  @override
  String toString() => message;
}

class _Busy implements Exception {
  final String message;
  /// true = limita de cereri (429), nu doar aglomerație.
  final bool quota;
  _Busy(this.message, {this.quota = false});
  @override
  String toString() => message;
}

class Gemini {
  /// Alias care trece automat pe cel mai nou model Flash.
  static const defaultModel = 'gemini-flash-latest';

  static Uri _url(String model) => Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent');

  static String _mime(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      case '.heic':
        return 'image/heic';
      case '.heif':
        return 'image/heif';
      default:
        return 'image/jpeg';
    }
  }

  /// Ultimul model folosit cu succes (poate diferi de cel cerut, după fallback).
  static String lastModel = defaultModel;

  /// Trimite cererea. Dacă modelul a fost retras, alege automat altul și îl
  /// salvează. Dacă e supraîncărcat (503/429), încearcă temporar alte modele.
  static Future<Map<String, dynamic>> _post(
      String key, String model, Map<String, dynamic> body) async {
    try {
      final j = await _postRaw(key, model, body);
      lastModel = model;
      return j;
    } on _ModelUnavailable {
      final better = await pickModel(key, exclude: model);
      if (better == null || better == model) rethrow;
      final p = await SharedPreferences.getInstance();
      await p.setString('gemini_model', better);
      final j = await _postRaw(key, better, body);
      lastModel = better;
      return j;
    } on _Busy catch (busy) {
      // Modelele Flash mari sunt des supraîncărcate → încercăm întâi Flash-Lite
      // (mai liber), apoi celelalte Flash. Ultimul care a mers e ținut minte.
      final ranked = await rankModels(key);
      final lite = ranked.where((m) => m.contains('lite')).toList();
      final full = ranked.where((m) => !m.contains('lite')).toList();
      final p = await SharedPreferences.getInstance();
      final good = p.getString('gemini_fallback_ok');
      // Cu poze (orare, bilete): întâi alte modele Flash complete, mai vechi și
      // mai libere, pentru că Lite citește slab pozele. Fără poze: întâi Lite.
      final hasImage = jsonEncode(body).contains('"inlineData"');
      final liteList = [
        ...lite,
        if (lite.isEmpty) 'gemini-flash-lite-latest',
        'gemini-2.5-flash-lite',
      ];
      final alts = <String>{
        if (good != null && (!hasImage || !good.contains('lite'))) good,
        if (hasImage) ...full,
        ...liteList,
        if (!hasImage) ...full,
      }..remove(model.trim());
      final tried = <String>[];
      var quota = busy.quota;
      for (final alt in alts.take(hasImage ? 3 : 2)) {
        tried.add(alt);
        try {
          final j = await _postRaw(key, alt, body, retries: 1);
          lastModel = alt; // doar pentru cererea asta; setarea rămâne neschimbată
          await p.setString('gemini_fallback_ok', alt);
          return j;
        } on _Busy catch (b) {
          quota = quota || b.quota;
          continue;
        } on _ModelUnavailable {
          continue;
        } on Exception {
          continue;
        }
      }
      if (quota) {
        throw Exception('Ai atins limita gratuită de cereri Gemini. Limita pe minut '
            'trece în ~1 minut; cea zilnică se resetează dimineața (ora Pacificului, '
            '~10:00 la noi). (${busy.message}; încercat și: ${tried.join(', ')})');
      }
      throw Exception('Gemini e foarte aglomerat acum, încearcă peste câteva minute. '
          '(${busy.message}; am încercat și: ${tried.join(', ')})');
    }
  }

  /// Model rapid (Flash-Lite) pentru cererile doar cu text. Pozele merg tot pe
  /// modelul principal, care le citește mai bine. Se poate opri din Setări.
  static Future<String> fastModel(String key, String main) async {
    final p = await SharedPreferences.getInstance();
    if (!(p.getBool('fast_on') ?? true)) return main;
    final cached = p.getString('gemini_fast_model');
    final ts = p.getInt('gemini_fast_ts') ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - ts < 7 * 24 * 3600 * 1000;
    if (cached != null && fresh) return cached;
    final ranked = await rankModels(key);
    final lite = ranked.where((m) => m.contains('lite')).toList();
    if (lite.isEmpty) return cached ?? main;
    await p.setString('gemini_fast_model', lite.first);
    await p.setInt('gemini_fast_ts', DateTime.now().millisecondsSinceEpoch);
    return lite.first;
  }

  /// Cel mai nou model Flash potrivit.
  static Future<String?> pickModel(String key, {String? exclude}) async {
    final list = await rankModels(key);
    list.remove(exclude?.trim());
    return list.isEmpty ? null : list.first;
  }

  /// Modelele Flash disponibile pentru cheie, de la cel mai bun la cel mai slab.
  static Future<List<String>> rankModels(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt('models_ts') ?? 0;
    final cached = prefs.getStringList('models_ranked');
    if (cached != null &&
        cached.isNotEmpty &&
        DateTime.now().millisecondsSinceEpoch - cachedAt < 24 * 3600 * 1000) {
      return List.of(cached);
    }
    final out = await _rankModelsFresh(key);
    if (out.isNotEmpty) {
      await prefs.setStringList('models_ranked', out);
      await prefs.setInt('models_ts', DateTime.now().millisecondsSinceEpoch);
    }
    return out;
  }

  static Future<List<String>> _rankModelsFresh(String key) async {
    final http.Response r;
    try {
      r = await Net.client.get(
        Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models?pageSize=200'),
        headers: {'x-goog-api-key': key.trim()},
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      return [];
    }
    if (r.statusCode != 200) return [];
    final models = (jsonDecode(utf8.decode(r.bodyBytes))['models'] as List?) ?? [];
    final names = <String>[];
    for (final m in models) {
      final methods = (m['supportedGenerationMethods'] as List?) ?? [];
      if (!methods.contains('generateContent')) continue;
      names.add((m['name'] as String).replaceFirst('models/', ''));
    }
    List<String> versions(RegExp re) {
      double ver(String n) {
        final mm = re.firstMatch(n)!;
        return int.parse(mm.group(1)!) + int.parse(mm.group(2) ?? '0') / 100;
      }

      return names.where(re.hasMatch).toList()
        ..sort((a, b) => ver(b).compareTo(ver(a)));
    }

    final out = <String>[
      ...versions(RegExp(r'^gemini-(\d+)(?:\.(\d+))?-flash$')),
      if (names.contains('gemini-flash-latest')) 'gemini-flash-latest',
      ...versions(RegExp(r'^gemini-(\d+)(?:\.(\d+))?-flash-lite$')),
      if (names.contains('gemini-flash-lite-latest')) 'gemini-flash-lite-latest',
    ];
    return out;
  }

  static final _noThinkingCfg = <String>{};

  /// Cerere „în flux” (SSE): răspunsul vine pe bucăți, deci conexiunea nu expiră
  /// cât timp Gemini lucrează. Expiră doar dacă nu vine nimic un timp lung.
  static Future<(int, Map<String, dynamic>)> _stream(
      String key, String model, String payload, bool hasImage) async {
    final gap = Duration(seconds: hasImage ? 120 : 90);
    final req = http.Request(
        'POST',
        Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/'
            '$model:streamGenerateContent?alt=sse'))
      ..headers.addAll({
        'Content-Type': 'application/json',
        'x-goog-api-key': key.trim(),
      })
      ..body = payload;
    final resp = await Net.client.send(req).timeout(gap);
    if (resp.statusCode != 200) {
      final body = await resp.stream.bytesToString().timeout(const Duration(seconds: 30));
      try {
        final d = jsonDecode(body);
        final m = d is List && d.isNotEmpty ? d.first : d;
        return (resp.statusCode, Map<String, dynamic>.from(m as Map));
      } catch (_) {
        return (resp.statusCode, <String, dynamic>{
          'error': {'message': 'HTTP ${resp.statusCode}'}
        });
      }
    }
    final text = StringBuffer();
    await for (final line in resp.stream
        .timeout(gap)
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty) continue;
      final chunk = jsonDecode(data);
      if (chunk is! Map) continue;
      if (chunk['error'] != null) {
        return (503, Map<String, dynamic>.from(chunk));
      }
      final cands = chunk['candidates'];
      if (cands is! List || cands.isEmpty) continue;
      final parts = (cands.first as Map)['content']?['parts'];
      if (parts is! List) continue;
      for (final p in parts) {
        if (p is Map && p['thought'] != true) text.write(p['text'] ?? '');
      }
    }
    return (200, <String, dynamic>{
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text.toString()}
            ]
          }
        }
      ]
    });
  }

  static Future<Map<String, dynamic>> _postRaw(
      String key, String model, Map<String, dynamic> body,
      {int retries = 2}) async {
    model = model.trim();
    final bodyHasImage = jsonEncode(body).contains('"inlineData"');
    final useThinking = !_noThinkingCfg.contains(model) &&
        (model.startsWith('gemini-3') || model.endsWith('-latest'));
    final Map<String, dynamic> sendBody = useThinking
        ? {
            ...body,
            'generationConfig': {
              ...((body['generationConfig'] as Map<String, dynamic>?) ?? {}),
              // Text: aproape fără „gândire” (mult mai rapid). Poze: puțină.
              'thinkingConfig': {'thinkingLevel': bodyHasImage ? 'low' : 'minimal'},
            },
          }
        : body;
    final payload = jsonEncode(sendBody);
    final hasImage = payload.contains('"inlineData"');
    int status = 0;
    Map<String, dynamic> j = const {};
    // Rețeaua de pe telefon poate tăia conexiunea (schimbare Wi-Fi/5G, aplicație
    // trecută în fundal) → reîncercăm de 2 ori înainte să afișăm eroarea.
    for (var attempt = 1;; attempt++) {
      try {
        (status, j) = await _stream(key, model, payload, hasImage);
        if (status == 503) {
          if (attempt >= retries) break;
          await Future.delayed(const Duration(seconds: 1));
          continue;
        }
        break;
      } on TimeoutException {
        Net.reset();
        if (hasImage) {
          // La poze nu trecem pe modele mai slabe; doar raportăm.
          throw Exception('Gemini n-a mai trimis nimic timp de 2 minute. Încearcă din nou '
              '(sau trimite poza mai decupată).');
        }
        throw _Busy('fără răspuns de la Gemini');
      } on Exception catch (e) {
        Net.reset();
        // DNS-ul telefonului nu găsește serverul → trecem pe DNS-over-HTTPS și reîncercăm.
        if (Net.isDnsError(e) && !Net.useDoh) {
          Net.useDoh = true;
          continue;
        }
        final transient = e is SocketException ||
            e is http.ClientException ||
            e is HandshakeException;
        if (!transient || attempt >= 3) {
          final t = e.toString();
          if (t.contains('NAME_NOT_RESOLVED') || t.contains('host lookup')) {
            throw Exception('Nu ajung la serverul Google nici prin DNS-ul telefonului, nici prin '
                'DNS-ul de rezervă. Verifică dacă ai internet sau un VPN / blocker de reclame activ.');
          }
          if (t.contains('INTERNET_DISCONNECTED') || t.contains('Network is unreachable')) {
            throw Exception('Nu ai conexiune la internet.');
          }
          throw Exception('Problemă de conexiune, încearcă din nou. ($e)');
        }
        await Future.delayed(Duration(seconds: 2 * attempt));
      }
    }
    final resp = (statusCode: status);
    if (resp.statusCode != 200) {
      final msg = (j['error']?['message'] ?? 'HTTP ${resp.statusCode}').toString();
      if (resp.statusCode == 400 && useThinking &&
          msg.toLowerCase().contains('thinking')) {
        _noThinkingCfg.add(model); // modelul nu acceptă setarea → fără ea
        return _postRaw(key, model, body, retries: retries);
      }
      final isQuota = resp.statusCode == 429 ||
          RegExp(r'quota|rate limit|resource_exhausted|exceeded',
                  caseSensitive: false)
              .hasMatch(msg);
      if (isQuota) throw _Busy(msg, quota: true);
      if (resp.statusCode == 503 ||
          RegExp(r'high demand|overloaded|unavailable', caseSensitive: false)
              .hasMatch(msg)) {
        throw _Busy(msg);
      }
      final gone = resp.statusCode == 404 ||
          RegExp(r'no longer available|not found|is not supported|deprecated|retired',
                  caseSensitive: false)
              .hasMatch(msg);
      if (gone && !msg.toLowerCase().contains('api key')) {
        throw _ModelUnavailable(msg);
      }
      throw Exception(msg);
    }
    return j;
  }

  static String _text(Map<String, dynamic> j) {
    final c = (j['candidates'] as List?) ?? [];
    if (c.isEmpty) throw Exception('Răspuns gol de la Gemini');
    final parts = (c.first['content']?['parts'] as List?) ?? [];
    return parts.map((x) => (x['text'] ?? '').toString()).join();
  }

  /// Returnează modelul care a răspuns.
  static Future<String> test(String key, String model) async {
    await _post(key, model, {
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': 'Răspunde doar cu OK.'}
          ]
        }
      ]
    });
    return lastModel;
  }

  static String _system(List<Event> upcoming, List<Note> openNotes,
      List<Rule> rules, bool thisWeekEven) {
    final rulesList = rules.isEmpty
        ? '(nicio regulă)'
        : rules
            .map((r) =>
                '- R${r.id}: ${r.title} · ${r.daysLabel} ${r.timeLabel} · ${r.parityLabel}'
                '${r.until != null ? ' · până pe ${DateFormat('yyyy-MM-dd').format(r.until!)}' : ''}'
                '${r.active ? '' : ' [oprită]'}')
            .join('\n');
    final notesList = openNotes.isEmpty
        ? '(nicio notiță)'
        : openNotes.take(30).map((n) => '- ${n.title}${n.pinned ? ' [fixată]' : ''}').join('\n');
    final now = DateTime.now();
    final f = DateFormat('yyyy-MM-dd EEE', 'ro');
    final list = upcoming.isEmpty
        ? '(niciun eveniment)'
        : upcoming
            .map((e) =>
                '- ${e.id != null ? '#${e.id} ' : ''}${f.format(e.start)} ${e.timeLabel} · ${e.title} [${e.category}]${e.priority ? ' [PRIORITAR]' : ''}${e.fromEmail ? ' [din email]' : ''}${e.recurring ? ' [recurent R${e.ruleId}]' : ''}')
            .join('\n');
    return '''
Ești asistentul de organizare al utilizatorului, într-o aplicație de calendar. Vorbești în română, scurt și la obiect.
Utilizatorul are un job și face un masterat, deci programul e încărcat.

Data și ora curentă: ${DateFormat('EEEE, yyyy-MM-dd HH:mm', 'ro').format(now)} (ora locală).

Săptămâna curentă este ${thisWeekEven ? 'PARĂ' : 'IMPARĂ'} (după setarea utilizatorului).

Program recurent existent (reguli):
$rulesList

Evenimente existente (#id = evenimente individuale, 30 de zile; aparițiile recurente doar pe 3 zile — pentru restul folosește regulile de mai sus și paritatea):
$list

Notițe deschise (lucruri fără dată):
$notesList

Răspunde STRICT cu un obiect JSON, fără alt text:
{
  "reply": "mesaj scurt pentru utilizator",
  "events": [
    {
      "title": "titlu scurt",
      "date": "YYYY-MM-DD",
      "start": "HH:MM",
      "end": "HH:MM" sau null,
      "category": "job" | "master" | "personal" | "altele",
      "priority": true | false,
      "reminder_minutes": 0 | 5 | 15 | 30 | 60 | 120 | 1440,
      "notes": "detalii utile (sală, adresă, ce trebuie adus etc.)",
      "attach_photo": true | false
    }
  ],
  "notes": [
    {
      "title": "titlu scurt",
      "body": "detalii (opțional)",
      "category": "job" | "master" | "personal" | "altele",
      "pinned": true | false,
      "attach_photo": true | false
    }
  ],
  "rules": [
    {
      "title": "ex. SDR curs (Zagan I.) · D Amf. RR",
      "days": [1, 3],
      "parity": "toate" | "pare" | "impare",
      "start": "HH:MM",
      "end": "HH:MM",
      "category": "job" | "master" | "personal" | "altele",
      "priority": true | false,
      "reminder_minutes": 0 | 15 | 30 | 60,
      "from": "YYYY-MM-DD" sau null,
      "until": "YYYY-MM-DD" sau null,
      "skip": ["YYYY-MM-DD"]
    }
  ],
  "this_week_parity": "para" | "impara" | null,
  "delete_events": [id],
  "delete_rules": [id],
  "update_events": [
    {"id": id, "title": "...", "date": "YYYY-MM-DD", "start": "HH:MM", "end": "HH:MM",
     "priority": true|false, "reminder_minutes": 30, "notes": "..."}
  ],
  "skip_rule_dates": [{"rule": id, "dates": ["YYYY-MM-DD"]}]
}

Reguli:
- Interpretează datele relative (azi, mâine, joi, săptămâna viitoare) față de data curentă.
- Dacă primești poze (orar, afiș, bilet, programare, captură de ecran, notiță), citește-le atent și extrage evenimentele.
- Tot ce se repetă săptămânal (orar de facultate, ture la job, „luni-vineri 10-16”) merge în "rules", NU în "events". O regulă pe fiecare activitate (materie + tip + oră). "days": 1=luni … 7=duminică.
- La orare: marcajul IMPAR/PAR → "parity": "impare"/"pare"; fără marcaj → "toate". Pune în titlu materia, tipul (curs/lab/sem/pr), profesorul și sala.
- Marcaje de tip „S 1–7” (doar săptămânile 1–7 ale semestrului): dacă știi săptămâna curentă a semestrului (ex. din poză), calculează "from"/"until"; altfel întreabă.
- "until": data cerută de utilizator (ex. „până la final de an” = 31 decembrie al anului curent). "from": null = de acum.
- Dacă în perioada unei reguli există o deplasare/concediu de mai multe zile în listă (ex. „Germania”), pune acele zile în "skip".
- Dacă utilizatorul spune că săptămâna curentă e pară/impară, pune "this_week_parity".
- Nu crea reguli care există deja (vezi lista de reguli).
- „Fără notificări” → "priority": false.
- "update_events": când utilizatorul vrea să MODIFICE un eveniment existent (mută ora/ziua, redenumește, îl face prioritar, adaugă detalii). Pune doar câmpurile care se schimbă și #id-ul din listă. Nu-l șterge și nu-l crea din nou.
- "skip_rule_dates": când o apariție din programul recurent nu are loc într-o zi (ex. „nu am curs de SDR pe 1 decembrie”, „luni sunt liber de la job”). Folosește R-id-ul regulii.
- "delete_events" / "delete_rules": doar când utilizatorul cere explicit să ștergi ceva (ex. „șterge orarul pus ca evenimente separate”, „șterge examenul de joi”). Folosește doar #id-uri / R-id-uri din listă.
- "priority": true când utilizatorul spune important/prioritar/urgent/să nu uit, sau pentru examene, termene limită, interviuri, prezentări, zboruri, trenuri.
- "attach_photo": true când poza conține informații pe care utilizatorul va vrea să le vadă la eveniment (bilet, afiș, orar, document, hartă).
- "category": "job" pentru serviciu, "master" pentru facultate/cursuri/cercetare/concursuri, "personal" pentru viața personală.
- Nu adăuga evenimente care există deja în listă.
- Dacă utilizatorul doar întreabă ceva (ex. „ce am mâine?”), răspunde din listă și pune "events": [].
- Lucrurile FĂRĂ dată/oră (idei, de cumpărat, de citit, de făcut „cândva”, „notează…”, „ține minte…”) merg în "notes", nu în "events". Nu cere oră pentru ele.
- "pinned": true doar dacă utilizatorul spune că e important / să nu uite.
- Dacă utilizatorul vrea clar un eveniment în calendar dar lipsește ziua, cere clarificări și pune "events": [].
- Dacă un eveniment nou se suprapune cu programul recurent sau cu alt eveniment, spune asta în "reply".
- Când utilizatorul întreabă ce are de făcut, poți menționa și notițele deschise relevante.
- În "reply", confirmă pe scurt ce ai adăugat.
''';
  }

  static Future<GeminiResult> ask({
    required String apiKey,
    required String model,
    required List<HistoryTurn> history,
    required String text,
    required List<String> images,
    required List<Event> upcoming,
    List<Note> openNotes = const [],
    List<Rule> rules = const [],
    bool thisWeekEven = true,
  }) async {
    final contents = <Map<String, dynamic>>[];
    for (final h in history) {
      if (contents.isEmpty && !h.user) continue; // trebuie să înceapă cu user
      contents.add({
        'role': h.user ? 'user' : 'model',
        'parts': [
          {'text': h.text.isEmpty ? '(poză)' : h.text}
        ],
      });
    }

    final parts = <Map<String, dynamic>>[];
    for (final path in images) {
      parts.add({
        'inlineData': {
          'mimeType': _mime(path),
          'data': base64Encode(await File(path).readAsBytes()),
        }
      });
    }
    parts.add({
      'text': text.isEmpty
          ? 'Analizează poza/pozele și adaugă în calendar ce găsești relevant.'
          : text
    });
    contents.add({'role': 'user', 'parts': parts});

    final useModel = images.isEmpty ? await fastModel(apiKey, model) : model;
    final j = await _post(apiKey, useModel, {
      'systemInstruction': {
        'parts': [
          {'text': _system(upcoming, openNotes, rules, thisWeekEven)}
        ]
      },
      'contents': contents,
      'generationConfig': {
        'responseMimeType': 'application/json',
        'temperature': 0.2,
      },
    });

    var raw = _text(j).trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceAll(RegExp(r'^```(json)?|```$'), '').trim();
    }
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final evs = <ProposedEvent>[];
    for (final x in (m['events'] as List? ?? [])) {
      if (x is! Map<String, dynamic>) continue;
      final e = _parse(x);
      if (e != null) evs.add(ProposedEvent(e, x['attach_photo'] == true));
    }
    final notes = <(Note, bool)>[];
    for (final x in (m['notes'] as List? ?? [])) {
      if (x is! Map<String, dynamic>) continue;
      final t = (x['title'] ?? '').toString().trim();
      if (t.isEmpty) continue;
      final cat = x['category'];
      notes.add((
        Note(
          title: t,
          body: (x['body'] ?? '').toString(),
          category: categories.containsKey(cat) ? cat as String : 'altele',
          pinned: x['pinned'] == true,
          source: 'chat',
        ),
        x['attach_photo'] == true,
      ));
    }
    final newRules = <Rule>[];
    for (final x in (m['rules'] as List? ?? [])) {
      if (x is! Map<String, dynamic>) continue;
      final r = parseRule(x);
      if (r != null) newRules.add(r);
    }
    final par = (m['this_week_parity'] ?? '').toString().toLowerCase();
    List<int> ids(dynamic v) => (v as List? ?? [])
        .map((e) => int.tryParse(e.toString().replaceAll(RegExp(r'[^0-9]'), '')))
        .whereType<int>()
        .toList();
    return GeminiResult(
      (m['reply'] ?? '').toString(),
      evs,
      notes: notes,
      rules: newRules,
      thisWeekEven: par.startsWith('par') ? true : par.startsWith('impar') ? false : null,
      deleteEvents: ids(m['delete_events']),
      deleteRules: ids(m['delete_rules']),
      updateEvents: [
        for (final x in (m['update_events'] as List? ?? []))
          if (x is Map && x['id'] != null) Map<String, dynamic>.from(x)
      ],
      skipRuleDates: [
        for (final x in (m['skip_rule_dates'] as List? ?? []))
          if (x is Map && int.tryParse('${x['rule']}'.replaceAll(RegExp(r'[^0-9]'), '')) != null)
            (
              int.parse('${x['rule']}'.replaceAll(RegExp(r'[^0-9]'), '')),
              [
                for (final d in (x['dates'] as List? ?? []))
                  if (DateTime.tryParse('$d') != null) '$d'
              ]
            )
      ],
    );
  }

  static Rule? parseRule(Map<String, dynamic> m) {
    final title = (m['title'] ?? '').toString().trim();
    final st = _hm(m['start']);
    final en = _hm(m['end']);
    if (title.isEmpty || st == null || en == null) return null;
    var days = 0;
    for (final d in (m['days'] as List? ?? [])) {
      final n = int.tryParse(d.toString());
      if (n != null && n >= 1 && n <= 7) days |= 1 << (n - 1);
    }
    if (days == 0) return null;
    final par = (m['parity'] ?? '').toString().toLowerCase();
    final cat = m['category'];
    DateTime? date(dynamic v) => v is String ? DateTime.tryParse(v) : null;
    return Rule(
      title: title,
      days: days,
      parity: par.startsWith('impar') ? 2 : par.startsWith('par') ? 1 : 0,
      startMin: st[0] * 60 + st[1],
      endMin: en[0] * 60 + en[1],
      category: categories.containsKey(cat) ? cat as String : 'master',
      priority: m['priority'] == true,
      reminderMinutes: m['reminder_minutes'] is num ? (m['reminder_minutes'] as num).toInt() : 30,
      from: date(m['from']),
      until: date(m['until']),
      skip: (m['skip'] as List? ?? [])
          .map((e) => e.toString())
          .where((e) => DateTime.tryParse(e) != null)
          .toList(),
    );
  }

  // ---------------- Email ----------------

  static const defaultEmailFilter =
      'masteratul RCC de la USV Suceava (cursuri, laboratoare, seminare, examene, '
      'colocvii, proiecte, teme, orar, secretariat, mesaje de la profesorii de la master) '
      'și concursuri / competiții / hackathoane / conferințe științifice / call-uri '
      'pentru lucrări la care poate participa ca student sau cu echipa de cercetare';

  /// Returnează evenimentele găsite; `emailIndex` arată din ce email vin.
  static Future<List<(Event, int)>> analyzeEmails({
    required String apiKey,
    required String model,
    required List<EmailSnippet> emails,
    required List<Event> upcoming,
    required String filter,
  }) async {
    if (emails.isEmpty) return [];
    final now = DateTime.now();
    final f = DateFormat('yyyy-MM-dd EEE', 'ro');
    final existing = upcoming.isEmpty
        ? '(niciun eveniment)'
        : upcoming
            .map((e) => '- ${f.format(e.start)} ${e.timeLabel} · ${e.title}')
            .join('\n');

    final buf = StringBuffer();
    for (var i = 0; i < emails.length; i++) {
      final e = emails[i];
      buf
        ..writeln('=== EMAIL #$i ===')
        ..writeln('De la: ${e.from}')
        ..writeln('Data: ${e.date == null ? '?' : DateFormat('yyyy-MM-dd HH:mm').format(e.date!)}')
        ..writeln('Subiect: ${e.subject}')
        ..writeln(e.body)
        ..writeln();
    }

    final system = '''
Analizezi emailurile primite de un student la master, ca să-i completezi calendarul.
Data și ora curentă: ${DateFormat('EEEE, yyyy-MM-dd HH:mm', 'ro').format(now)}.

Utilizatorul vrea în calendar DOAR evenimente legate de:
$filter

IGNORĂ complet orice altceva: newslettere, reclame, magazine online, bănci, rețele sociale,
jobul (Flanco/retail), alte programe de studiu sau facultăți care nu îl privesc, emailuri fără dată concretă.

Pentru emailurile relevante, extrage evenimentele cu dată: cursuri, laboratoare, examene, colocvii,
prezentări, ședințe, concursuri, hackathoane, conferințe, termene limită (predare proiect, înscriere, trimitere lucrare).
- Termen limită fără oră: pune start "12:00", titlul începe cu "Termen: ".
- Examene, termene limită și concursuri: "priority": true, "reminder_minutes": 1440.
- Ignoră evenimentele din trecut.
- Nu dubla evenimente deja existente în calendar:
$existing
- În "notes" pune detaliile utile: sala/locația, link, ce trebuie pregătit sau trimis.
- Dacă niciun email nu e relevant, întoarce "events": [].

Răspunde STRICT cu JSON:
{"events": [{"email": <numărul emailului>, "title": "...", "date": "YYYY-MM-DD", "start": "HH:MM",
"end": "HH:MM" sau null, "category": "master", "priority": true|false,
"reminder_minutes": 0|15|30|60|120|1440, "notes": "..."}]}
''';

    final j = await _post(apiKey, model, {
      'systemInstruction': {
        'parts': [
          {'text': system}
        ]
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': buf.toString()}
          ]
        }
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'temperature': 0.1,
      },
    });

    var raw = _text(j).trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceAll(RegExp(r'^```(json)?|```$'), '').trim();
    }
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final out = <(Event, int)>[];
    for (final x in (m['events'] as List? ?? [])) {
      if (x is! Map<String, dynamic>) continue;
      final e = _parse(x);
      final idx = x['email'] is num ? (x['email'] as num).toInt() : -1;
      if (e == null || e.start.isBefore(now.subtract(const Duration(hours: 1)))) {
        continue;
      }
      e.source = 'email';
      if (idx >= 0 && idx < emails.length) {
        final src = emails[idx];
        final origin = 'Din email: „${src.subject}” — ${src.from}';
        e.notes = e.notes.isEmpty ? origin : '${e.notes}\n\n$origin';
      }
      out.add((e, idx));
    }
    return out;
  }

  static Event? _parse(Map<String, dynamic> m) {
    try {
      final d = DateTime.parse(m['date'] as String);
      final st = _hm(m['start']) ?? const [9, 0];
      final start = DateTime(d.year, d.month, d.day, st[0], st[1]);
      DateTime? end;
      final en = _hm(m['end']);
      if (en != null) {
        end = DateTime(d.year, d.month, d.day, en[0], en[1]);
        if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
      }
      final cat = m['category'];
      return Event(
        title: (m['title'] ?? 'Eveniment').toString(),
        start: start,
        end: end,
        priority: m['priority'] == true,
        reminderMinutes: m['reminder_minutes'] is num
            ? (m['reminder_minutes'] as num).toInt()
            : 30,
        notes: (m['notes'] ?? '').toString(),
        category: categories.containsKey(cat) ? cat as String : 'altele',
      );
    } catch (_) {
      return null;
    }
  }

  /// Aplică pe [e] câmpurile din [u] (din "update_events"). Returnează true dacă s-a schimbat ceva.
  static bool applyUpdate(Event e, Map<String, dynamic> u) {
    var changed = false;
    final oldDur = e.end?.difference(e.start);
    if (u['title'] is String && (u['title'] as String).trim().isNotEmpty) {
      e.title = (u['title'] as String).trim();
      changed = true;
    }
    final date = u['date'] is String ? DateTime.tryParse(u['date']) : null;
    final st = _hm(u['start']);
    if (date != null || st != null) {
      final d = date ?? e.start;
      final h = st ?? [e.start.hour, e.start.minute];
      e.start = DateTime(d.year, d.month, d.day, h[0], h[1]);
      // Păstrăm durata dacă nu s-a dat o oră nouă de sfârșit.
      if (oldDur != null) e.end = e.start.add(oldDur);
      changed = true;
    }
    final en = _hm(u['end']);
    if (en != null) {
      var end = DateTime(e.start.year, e.start.month, e.start.day, en[0], en[1]);
      if (!end.isAfter(e.start)) end = end.add(const Duration(days: 1));
      e.end = end;
      changed = true;
    }
    if (u['priority'] is bool) {
      e.priority = u['priority'] as bool;
      changed = true;
    }
    if (u['reminder_minutes'] is num) {
      e.reminderMinutes = (u['reminder_minutes'] as num).toInt();
      changed = true;
    }
    if (u['notes'] is String) {
      e.notes = u['notes'] as String;
      changed = true;
    }
    return changed;
  }

  static List<int>? _hm(dynamic v) {
    if (v is! String) return null;
    final mm = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(v.trim());
    if (mm == null) return null;
    return [int.parse(mm.group(1)!), int.parse(mm.group(2)!)];
  }
}
