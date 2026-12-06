import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai.dart';
import 'l10n.dart';
import 'models.dart';
import 'net.dart';

class ProposedEvent {
  final Event event;
  final bool attachPhoto;
  ProposedEvent(this.event, this.attachPhoto);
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
        throw Exception(tr(
            'Ai atins limita gratuită de cereri Gemini. Limita pe minut trece în ~1 minut; '
            'cea zilnică se resetează o dată pe zi. (${busy.message})',
            'You reached the free Gemini request limit. The per-minute limit resets in ~1 minute; '
            'the daily one resets once a day. (${busy.message})'));
      }
      throw Exception(tr(
          'Gemini e foarte aglomerat acum, încearcă peste câteva minute. (${busy.message}; '
          'am încercat și: ${tried.join(', ')})',
          'Gemini is very busy right now, try again in a few minutes. (${busy.message}; '
          'also tried: ${tried.join(', ')})'));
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
          throw Exception(tr(
              'Gemini n-a mai trimis nimic timp de 2 minute. Încearcă din nou (sau trimite poza mai decupată).',
              'Gemini sent nothing for 2 minutes. Try again (or send a tighter crop).'));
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
            throw Exception(tr(
                'Nu ajung la serverul Google. Verifică dacă ai internet sau un VPN / blocker de reclame activ.',
                'Cannot reach the Google server. Check your internet or any VPN / ad blocker.'));
          }
          if (t.contains('INTERNET_DISCONNECTED') || t.contains('Network is unreachable')) {
            throw Exception(tr('Nu ai conexiune la internet.', 'No internet connection.'));
          }
          throw Exception(tr('Problemă de conexiune, încearcă din nou. ($e)',
              'Connection problem, try again. ($e)'));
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
    if (c.isEmpty) throw Exception(tr('Răspuns gol de la Gemini', 'Empty reply from Gemini'));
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

  /// Cerere generică (folosită prin Ai.complete): sistem + istoric + text + poze.
  static Future<String> complete(String key, String model,
      {required String system,
      List<AiTurn> history = const [],
      required String text,
      List<String> images = const [],
      bool json = true}) async {
    final contents = <Map<String, dynamic>>[];
    for (final h in history) {
      if (contents.isEmpty && !h.user) continue; // trebuie să înceapă cu user
      contents.add({
        'role': h.user ? 'user' : 'model',
        'parts': [
          {'text': h.text.isEmpty ? '…' : h.text}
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
    parts.add({'text': text});
    contents.add({'role': 'user', 'parts': parts});
    final useModel = images.isEmpty ? await fastModel(key, model) : model;
    final j = await _post(key, useModel, {
      'systemInstruction': {
        'parts': [
          {'text': system}
        ]
      },
      'contents': contents,
      'generationConfig': {
        if (json) 'responseMimeType': 'application/json',
        'temperature': 0.2,
      },
    });
    return _text(j);
  }

  static String _system(List<Event> upcoming, List<Note> openNotes,
      List<Rule> rules, bool thisWeekEven) {
    final rulesList = rules.isEmpty
        ? '(none)'
        : rules
            .map((r) =>
                '- R${r.id}: ${r.title} · ${r.daysLabel} ${r.timeLabel} · ${r.parityLabel}'
                '${r.until != null ? ' · until ${DateFormat('yyyy-MM-dd').format(r.until!)}' : ''}'
                '${r.active ? '' : ' [paused]'}')
            .join('\n');
    final notesList = openNotes.isEmpty
        ? '(none)'
        : openNotes
            .take(30)
            .map((n) => '- ${n.title}${n.pinned ? ' [pinned]' : ''}')
            .join('\n');
    final now = DateTime.now();
    final f = DateFormat('yyyy-MM-dd EEE', 'en');
    final list = upcoming.isEmpty
        ? '(none)'
        : upcoming
            .map((e) =>
                '- ${e.id != null ? '#${e.id} ' : ''}${f.format(e.start)} ${e.timeLabel} · ${e.title} [${e.category}]${e.priority ? ' [PRIORITY]' : ''}${e.recurring ? ' [recurring R${e.ruleId}]' : ''}')
            .join('\n');
    final lang = L.en ? 'English' : 'Romanian';
    return '''
You are the scheduling assistant inside a calendar app for people who juggle work shifts and studies.
Always write "reply" in $lang (or in the language the user writes in). Be short and to the point.

Current date and time: ${DateFormat('EEEE, yyyy-MM-dd HH:mm', 'en').format(now)} (local time).
The current week is ${thisWeekEven ? 'EVEN' : 'ODD'} (user setting, for alternating schedules).

Existing recurring schedule (rules):
$rulesList

Existing events (#id = single events for 30 days; recurring occurrences only for 3 days — use the rules and parity for the rest):
$list

Open notes (things without a date):
$notesList

Answer STRICTLY with one JSON object and nothing else:
{
  "reply": "short message for the user",
  "events": [
    {"title": "short title", "date": "YYYY-MM-DD", "start": "HH:MM", "end": "HH:MM" or null,
     "category": "job" | "master" | "invatat" | "drum" | "personal" | "social" | "altele",
     "priority": true | false, "reminder_minutes": 0 | 5 | 15 | 30 | 60 | 120 | 1440,
     "notes": "useful details (room, address, what to bring)", "attach_photo": true | false}
  ],
  "notes": [
    {"title": "short title", "body": "details (optional)", "category": "...", "pinned": true | false,
     "attach_photo": true | false}
  ],
  "rules": [
    {"title": "e.g. Math lecture (Prof. X) · Room 101", "days": [1, 3],
     "parity": "all" | "even" | "odd", "start": "HH:MM", "end": "HH:MM", "category": "...",
     "priority": true | false, "reminder_minutes": 0 | 15 | 30 | 60,
     "from": "YYYY-MM-DD" or null, "until": "YYYY-MM-DD" or null, "skip": ["YYYY-MM-DD"]}
  ],
  "this_week_parity": "even" | "odd" | null,
  "delete_events": [id],
  "delete_rules": [id],
  "update_events": [
    {"id": id, "title": "...", "date": "YYYY-MM-DD", "start": "HH:MM", "end": "HH:MM",
     "priority": true|false, "reminder_minutes": 30, "notes": "..."}
  ],
  "skip_rule_dates": [{"rule": id, "dates": ["YYYY-MM-DD"]}]
}

Categories: "job" = work / shifts, "master" = school / university / classes, "invatat" = studying,
"drum" = commute / travel, "personal", "social" = friends / family / going out, "altele" = other.

Rules:
- Interpret relative dates (today, tomorrow, Thursday, next week) relative to the current date.
- If you receive photos (timetable, poster, ticket, appointment, screenshot, note), read them carefully and extract the events.
- Anything that repeats weekly (class timetable, work shifts, "Mon-Fri 10-16") goes into "rules", NOT "events". One rule per activity. "days": 1=Monday … 7=Sunday.
- Timetables: ODD/EVEN week markers (RO: IMPAR/PAR) → "parity": "odd"/"even"; no marker → "all". Put subject, type, teacher and room in the title.
- Do not create rules that already exist.
- "update_events": when the user wants to CHANGE an existing event. Only changed fields plus the #id.
- "skip_rule_dates": when one occurrence of a recurring rule does not happen on a day. Use the rule's R-id.
- "delete_events" / "delete_rules": only when the user explicitly asks to delete something. Only ids from the lists.
- "priority": true for important/urgent items, exams, deadlines, interviews, presentations, flights, trains.
- Things WITHOUT a date/time (ideas, to buy, to read, "note that…") go into "notes", not "events".
- If the user clearly wants a calendar event but the day is missing, ask and return "events": [].
- If a new event overlaps the recurring schedule or another event, say so in "reply".
- If the user only asks something ("what do I have tomorrow?"), answer from the lists with empty arrays.
- In "reply", briefly confirm what you added or changed.
''';
  }

  static Future<GeminiResult> ask({
    required AiConfig cfg,
    required List<HistoryTurn> history,
    required String text,
    required List<String> images,
    required List<Event> upcoming,
    List<Note> openNotes = const [],
    List<Rule> rules = const [],
    bool thisWeekEven = true,
  }) async {
    final raw = await Ai.complete(
      cfg,
      system: _system(upcoming, openNotes, rules, thisWeekEven),
      history: [for (final h in history) (user: h.user, text: h.text)],
      text: text.isEmpty
          ? 'Analyze the photo(s) and add to the calendar what is relevant.'
          : text,
      images: images,
    );
    final m = jsonDecode(Ai.extractJson(raw)) as Map<String, dynamic>;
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
      thisWeekEven: _isEven(par),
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

  /// "even"/"para" → true, "odd"/"impara" → false.
  static bool? _isEven(String par) {
    if (par.startsWith('even') || par.startsWith('par')) return true;
    if (par.startsWith('odd') || par.startsWith('impar')) return false;
    return null;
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
    final parity = _isEven(par);
    final cat = m['category'];
    DateTime? date(dynamic v) => v is String ? DateTime.tryParse(v) : null;
    return Rule(
      title: title,
      days: days,
      parity: parity == null ? 0 : (parity ? 1 : 2),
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
        title: (m['title'] ?? tr('Eveniment', 'Event')).toString(),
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
