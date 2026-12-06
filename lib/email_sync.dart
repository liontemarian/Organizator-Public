import 'package:enough_mail_plus/enough_mail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'gemini.dart';
import 'models.dart';
import 'notifications.dart';

class EmailConfig {
  String host;
  int port;
  String address;
  String password;
  bool enabled;
  int intervalMinutes;
  String filter;

  /// Cuvinte cheie (separate prin virgulă). Doar emailurile care conțin unul
  /// dintre ele (sau vin de la usv.ro) ajung la Gemini → mult mai puține cereri.
  String keywords;

  static const defaultKeywords =
      'usv, rcc, master, curs, laborator, seminar, examen, colocviu, sesiune, '
      'restanta, orar, proiect, prezentare, secretariat, decanat, fiesc, '
      'concurs, competitie, competition, hackathon, olimpiada, conferinta, '
      'conference, call for papers, workshop, simpozion, deadline, termen, '
      'inscriere, registration, cercetare, lucrare stiintifica, medica';

  EmailConfig({
    this.keywords = defaultKeywords,
    this.host = 'imap.gmail.com',
    this.port = 993,
    this.address = '',
    this.password = '',
    this.enabled = false,
    this.intervalMinutes = 180,
    this.filter = Gemini.defaultEmailFilter,
  });

  bool get complete =>
      host.isNotEmpty && address.isNotEmpty && password.isNotEmpty;

  static const _secure = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));

  static Future<EmailConfig> load() async {
    final p = await SharedPreferences.getInstance();
    return EmailConfig(
      host: p.getString('email_host') ?? 'imap.gmail.com',
      port: p.getInt('email_port') ?? 993,
      address: p.getString('email_address') ?? '',
      password: await _secure.read(key: 'email_password') ?? '',
      enabled: p.getBool('email_enabled') ?? false,
      intervalMinutes: p.getInt('email_interval') ?? 180,
      keywords: p.getString('email_keywords') ?? defaultKeywords,
      filter: p.getString('email_filter') ?? Gemini.defaultEmailFilter,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    final oldAccount =
        '${p.getString('email_host')}|${p.getString('email_address')}';
    await p.setString('email_host', host.trim());
    await p.setInt('email_port', port);
    await p.setString('email_address', address.trim());
    await p.setBool('email_enabled', enabled);
    await p.setInt('email_interval', intervalMinutes);
    await p.setString(
        'email_filter', filter.trim().isEmpty ? Gemini.defaultEmailFilter : filter.trim());
    await p.setString('email_keywords',
        keywords.trim().isEmpty ? defaultKeywords : keywords.trim());
    await _secure.write(key: 'email_password', value: password);
    // Cont schimbat → pornim de la zero cu UID-urile.
    if (oldAccount != '${host.trim()}|${address.trim()}') {
      await p.remove('email_last_uid');
      await p.remove('email_uidvalidity');
    }
  }
}

class SyncResult {
  final int checked;
  final List<Event> added;
  final String? error;

  /// Câte emailuri au trecut de filtrul local și au ajuns la Gemini.
  final int analyzed;
  SyncResult(this.checked, this.added, [this.error, this.analyzed = 0]);

  String get summary {
    if (error != null) return 'Eroare: $error';
    if (checked == 0) return 'Niciun email nou.';
    if (analyzed == 0) {
      return '$checked emailuri noi, niciunul despre facultate sau concursuri '
          '(fără cerere la Gemini).';
    }
    return '$checked emailuri noi, $analyzed relevante trimise la Gemini, '
        '${added.length} evenimente adăugate.';
  }
}

class EmailSync {
  static bool _running = false;

  /// Cât de departe în urmă se uită la prima verificare.
  static const firstRunDays = 14;

  /// Maxim de emailuri analizate la o rulare (cele mai noi).
  static const maxPerRun = 15;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  static String _imapDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${_months[d.month - 1]}-${d.year}';

  static Future<ImapClient> _connect(EmailConfig c) async {
    final client = ImapClient(isLogEnabled: false);
    await client.connectToServer(c.host.trim(), c.port, isSecure: true);
    await client.login(c.address.trim(), c.password);
    return client;
  }

  static Future<void> _close(ImapClient client) async {
    try {
      await client.logout();
    } catch (_) {}
    try {
      await client.disconnect();
    } catch (_) {}
  }

  /// Returnează câte mesaje are inboxul.
  static Future<int> test(EmailConfig c) async {
    final client = await _connect(c);
    try {
      final box = await client.selectInbox();
      return box.messagesExists;
    } finally {
      await _close(client);
    }
  }

  static Future<SyncResult> run({bool notify = false}) async {
    if (_running) return SyncResult(0, [], 'O verificare e deja în curs');
    _running = true;
    final p = await SharedPreferences.getInstance();
    SyncResult res;
    try {
      res = await _run(p);
    } catch (e) {
      res = SyncResult(0, [], e.toString());
    } finally {
      _running = false;
    }
    await p.setString('email_last_status',
        '${DateTime.now().toIso8601String()}|${res.summary}');
    if (notify) await Notif.emailSummary(res.added);
    return res;
  }

  static Future<SyncResult> _run(SharedPreferences p) async {
    final cfg = await EmailConfig.load();
    if (!cfg.complete) throw Exception('Emailul nu e configurat în Setări');
    final apiKey = p.getString('gemini_key') ?? '';
    if (apiKey.isEmpty) throw Exception('Lipsește cheia Gemini');
    final model = await Gemini.fastModel(
        apiKey, p.getString('gemini_model') ?? Gemini.defaultModel);

    final client = await _connect(cfg);
    final snippets = <EmailSnippet>[];
    int maxUid = p.getInt('email_last_uid') ?? 0;
    try {
      final box = await client.selectInbox();
      final validity = box.uidValidity ?? 0;
      var lastUid = p.getInt('email_last_uid') ?? 0;
      if ((p.getInt('email_uidvalidity') ?? -1) != validity) {
        lastUid = 0;
        maxUid = 0;
        await p.setInt('email_uidvalidity', validity);
      }

      final criteria = lastUid > 0
          ? 'UID ${lastUid + 1}:*'
          : 'SINCE ${_imapDate(DateTime.now().subtract(const Duration(days: firstRunDays)))}';
      final search = await client.uidSearchMessages(searchCriteria: criteria);
      var uids = (search.matchingSequence?.toList() ?? <int>[])
          .where((u) => u > lastUid)
          .toList()
        ..sort();
      if (uids.isEmpty) return SyncResult(0, []);
      maxUid = uids.last;
      if (uids.length > maxPerRun) uids = uids.sublist(uids.length - maxPerRun);

      final fetch = await client.uidFetchMessages(
          MessageSequence.fromIds(uids, isUid: true), 'BODY.PEEK[]');
      for (final m in fetch.messages) {
        snippets.add(_snippet(m));
      }
    } finally {
      await _close(client);
    }

    // Filtru local, gratuit: doar emailurile cu cuvinte cheie ajung la Gemini.
    final kws = cfg.keywords
        .split(',')
        .map((k) => _plain(k.trim()))
        .where((k) => k.length >= 3)
        .toList();
    final relevant = snippets.where((s) {
      if (s.from.toLowerCase().contains('usv.ro')) return true;
      final txt = _plain('${s.subject}\n${s.from}\n${s.body}');
      return kws.any(txt.contains);
    }).toList();
    if (relevant.isEmpty) {
      await p.setInt('email_last_uid', maxUid);
      return SyncResult(snippets.length, []);
    }

    final now = DateTime.now();
    final upcoming = await Db.range(
        DateUtils.dateOnly(now), now.add(const Duration(days: 60)));
    final found = await Gemini.analyzeEmails(
      apiKey: apiKey,
      model: model,
      emails: relevant,
      upcoming: upcoming,
      filter: cfg.filter,
    );
    final added = <Event>[];
    for (final (e, _) in found) {
      await Db.save(e);
      added.add(e);
    }
    // Salvăm progresul abia după ce Gemini a răspuns, ca să nu pierdem emailuri la eroare.
    await p.setInt('email_last_uid', maxUid);
    return SyncResult(snippets.length, added, null, relevant.length);
  }

  /// Litere mici, fără diacritice (ca „înscriere” să se potrivească cu „inscriere”).
  static String _plain(String s) {
    const from = 'ăâîșşțţĂÂÎȘŞȚŢ';
    const to = 'aaissttaaisstt';
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().toLowerCase();
  }

  static EmailSnippet _snippet(MimeMessage m) {
    final from = m.from?.isNotEmpty == true
        ? (m.from!.first.personalName?.isNotEmpty == true
            ? '${m.from!.first.personalName} <${m.from!.first.email}>'
            : m.from!.first.email)
        : '?';
    var body = m.decodeTextPlainPart();
    if (body == null || body.trim().isEmpty) {
      body = _stripHtml(m.decodeTextHtmlPart() ?? '');
    }
    body = body
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('>')) // fără citatele din reply
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (body.length > 1500) body = '${body.substring(0, 1500)}…';
    return EmailSnippet(from, m.decodeSubject() ?? '(fără subiect)', m.decodeDate(), body);
  }

  static String _stripHtml(String html) => html
      .replaceAll(RegExp(r'<(style|script)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</tr>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'[ \t]+'), ' ');
}
