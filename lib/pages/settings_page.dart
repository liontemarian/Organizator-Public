import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../background.dart';
import '../backup.dart';
import '../cal_sync.dart';
import '../summary.dart';
import 'rules_page.dart';
import '../email_sync.dart';
import '../db.dart';
import '../gemini.dart';
import '../models.dart';
import '../notifications.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // Gemini
  final _key = TextEditingController();
  final _model = TextEditingController(text: Gemini.defaultModel);
  bool _showKey = false;
  bool _testing = false;
  bool _fast = true;
  bool _exact = false;

  // Email
  final _host = TextEditingController(text: 'imap.gmail.com');
  final _port = TextEditingController(text: '993');
  final _addr = TextEditingController();
  final _pass = TextEditingController();
  final _filter = TextEditingController(text: Gemini.defaultEmailFilter);
  final _kw = TextEditingController(text: EmailConfig.defaultKeywords);
  bool _showPass = false;
  bool _emailOn = false;
  int _interval = 180;
  bool _emailBusy = false;
  String _status = '';

  // Organizare
  bool _summaryOn = true;
  int _summaryMin = 450;
  bool _calOn = false;
  int? _calId;
  String _calName = '';
  bool _calBusy = false;
  bool _backupBusy = false;
  int _ruleCount = 0;

  static const _intervals = {
    30: 'La 30 de minute',
    60: 'La o oră',
    180: 'La 3 ore',
    360: 'La 6 ore',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    _key.text = p.getString('gemini_key') ?? '';
    _model.text = p.getString('gemini_model') ?? Gemini.defaultModel;
    _exact = await Notif.canExact();
    _fast = p.getBool('fast_on') ?? true;
    final c = await EmailConfig.load();
    _host.text = c.host;
    _port.text = '${c.port}';
    _addr.text = c.address;
    _pass.text = c.password;
    _filter.text = c.filter;
    _kw.text = c.keywords;
    _emailOn = c.enabled;
    _interval = _intervals.containsKey(c.intervalMinutes) ? c.intervalMinutes : 60;
    _status = _fmtStatus(p.getString('email_last_status'));
    _summaryOn = await DailySummary.enabled();
    _summaryMin = await DailySummary.minute();
    _calOn = p.getBool('cal_sync_on') ?? false;
    _calId = p.getInt('cal_sync_id');
    _calName = p.getString('cal_sync_name') ?? '';
    _ruleCount = (await Db.rules()).length;
    if (mounted) setState(() {});
  }

  String _fmtStatus(String? s) {
    if (s == null || !s.contains('|')) return 'Încă nu s-a verificat.';
    final i = s.indexOf('|');
    final t = DateTime.tryParse(s.substring(0, i));
    final when = t == null ? '' : DateFormat('d MMM, HH:mm', 'ro').format(t);
    return 'Ultima verificare: $when — ${s.substring(i + 1)}';
  }

  EmailConfig get _cfg => EmailConfig(
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 993,
        address: _addr.text.trim(),
        password: _pass.text.replaceAll(' ', ''), // parolele Google vin cu spații
        enabled: _emailOn,
        intervalMinutes: _interval,
        filter: _filter.text,
        keywords: _kw.text,
      );

  Future<void> _saveGemini() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('gemini_key', _key.text.trim());
    await p.setString('gemini_model',
        _model.text.trim().isEmpty ? Gemini.defaultModel : _model.text.trim());
    _snack('Salvat.');
  }

  Future<void> _testGemini() async {
    setState(() => _testing = true);
    try {
      final used = await Gemini.test(_key.text.trim(), _model.text.trim());
      if (used != _model.text.trim()) {
        _model.text = used;
        await _saveGemini();
      }
      _snack('Merge! Gemini răspunde (model: $used).');
    } catch (e) {
      _snack('Eroare: $e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _saveEmail() async {
    final c = _cfg;
    await c.save();
    try {
      await Background.apply(c, force: true);
    } catch (e) {
      _snack('Salvat, dar verificarea în fundal nu a pornit: $e');
      return;
    }
    _snack(c.enabled && c.complete
        ? 'Salvat. Verific emailul ${_intervals[_interval]!.toLowerCase()}.'
        : 'Salvat.');
  }

  Future<void> _testEmail() async {
    setState(() => _emailBusy = true);
    try {
      final n = await EmailSync.test(_cfg);
      _snack('Conectat! Inboxul are $n mesaje.');
    } catch (e) {
      _snack('Nu m-am putut conecta: $e');
    } finally {
      if (mounted) setState(() => _emailBusy = false);
    }
  }

  Future<void> _syncNow() async {
    await _cfg.save();
    setState(() => _emailBusy = true);
    final r = await EmailSync.run();
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _emailBusy = false;
      _status = _fmtStatus(p.getString('email_last_status'));
    });
    _snack(r.summary);
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  InputDecoration _dec(String label, {String? helper, Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
        suffixIcon: suffix,
      );

  // ---------------- Google Calendar ----------------

  Future<void> _chooseCalendar() async {
    setState(() => _calBusy = true);
    try {
      if (!await CalSync.requestPermission()) {
        _snack('Fără permisiunea la calendar nu pot sincroniza.');
        return;
      }
      final cals = await CalSync.calendars();
      if (!mounted) return;
      if (cals.isEmpty) {
        _snack('Nu am găsit niciun calendar în care să pot scrie.');
        return;
      }
      cals.sort((a, b) => (b.isGoogle ? 1 : 0) - (a.isGoogle ? 1 : 0));
      final chosen = await showModalBottomSheet<DeviceCalendar>(
        context: context,
        builder: (c) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            const ListTile(
              title: Text('Alege calendarul'),
              subtitle: Text('Alege-l pe cel cu adresa ta de Gmail ca să apară în Google Calendar.'),
            ),
            for (final cal in cals)
              ListTile(
                leading: Icon(cal.isGoogle ? Icons.cloud_done_outlined : Icons.phone_android),
                title: Text(cal.name),
                subtitle: Text(cal.account),
                trailing: cal.id == _calId ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, cal),
              ),
          ]),
        ),
      );
      if (chosen == null) return;
      final p = await SharedPreferences.getInstance();
      if (_calOn && _calId != null && _calId != chosen.id) {
        await CalSync.removeAll(); // mutăm totul în noul calendar
      }
      await p.setBool('cal_sync_on', true);
      await p.setInt('cal_sync_id', chosen.id);
      await p.setString('cal_sync_name', chosen.label);
      setState(() {
        _calOn = true;
        _calId = chosen.id;
        _calName = chosen.label;
      });
      final n = await CalSync.syncAll(all: true);
      _snack('Sincronizat: $n elemente trimise în „${chosen.name}”.');
    } catch (e) {
      _snack('Eroare calendar: $e');
    } finally {
      if (mounted) setState(() => _calBusy = false);
    }
  }

  Future<void> _disableCalendar() async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Oprești sincronizarea?'),
        content: const Text('Vrei să șterg și evenimentele puse de aplicație în Google Calendar?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Le las acolo')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Șterge-le')),
        ],
      ),
    );
    if (remove == null) return;
    setState(() => _calBusy = true);
    if (remove) await CalSync.removeAll();
    final p = await SharedPreferences.getInstance();
    await p.setBool('cal_sync_on', false);
    if (mounted) setState(() => _calOn = _calBusy = false);
  }

  // ---------------- Backup ----------------

  Future<void> _export() async {
    setState(() => _backupBusy = true);
    try {
      final ok = await Backup.export();
      _snack(ok ? 'Backup salvat.' : 'Anulat.');
    } catch (e) {
      _snack('Eroare backup: $e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _import() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restaurezi un backup?'),
        content: const Text(
            'Evenimentele, programul recurent și notițele de acum vor fi ÎNLOCUITE cu cele din backup.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Nu')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Restaurează')),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _backupBusy = true);
    try {
      final ok = await Backup.import();
      _snack(ok ? 'Backup restaurat.' : 'Anulat.');
      await _load();
    } catch (e) {
      _snack('Eroare la restaurare: $e');
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final small = TextStyle(fontSize: 12, color: cs.outline);
    return Scaffold(
      appBar: AppBar(title: const Text('Setări')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // ---------------- Organizare ----------------
        Text('Organizare', style: tt.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.repeat),
          title: const Text('Program recurent'),
          subtitle: Text(_ruleCount == 0
              ? 'Job, facultate… pe săptămâni pare / impare'
              : '$_ruleCount reguli · săptămâni pare / impare'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(
                context, MaterialPageRoute(builder: (_) => const RulesPage()));
            _load();
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.wb_sunny_outlined),
          title: const Text('Rezumatul zilei'),
          subtitle: Text(_summaryOn
              ? 'Notificare în fiecare dimineață la ${Rule.fmtMin(_summaryMin)} (fără Gemini)'
              : 'Oprit'),
          value: _summaryOn,
          onChanged: (v) async {
            setState(() => _summaryOn = v);
            await DailySummary.setSettings(v, _summaryMin);
          },
        ),
        if (_summaryOn)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.schedule),
              label: Text('Schimbă ora (${Rule.fmtMin(_summaryMin)})'),
              onPressed: () async {
                final t = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(hour: _summaryMin ~/ 60, minute: _summaryMin % 60));
                if (t == null) return;
                setState(() => _summaryMin = t.hour * 60 + t.minute);
                await DailySummary.setSettings(true, _summaryMin);
              },
            ),
          ),
        const Divider(height: 32),

        // ---------------- Google Calendar ----------------
        Text('Google Calendar', style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            'Trimite evenimentele și programul recurent în calendarul contului Google de pe telefon, '
            'ca să le vezi și pe laptop. Sens unic: din aplicație spre Google Calendar.',
            style: small),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(_calOn ? Icons.cloud_done : Icons.cloud_off_outlined,
              color: _calOn ? Colors.green : null),
          title: Text(_calOn ? 'Activ' : 'Oprit'),
          subtitle: _calOn ? Text(_calName) : null,
          trailing: _calBusy ? _spinner() : null,
        ),
        Row(children: [
          Expanded(
            child: FilledButton.tonal(
              onPressed: _calBusy ? null : _chooseCalendar,
              child: Text(_calOn ? 'Schimbă / resincronizează' : 'Activează'),
            ),
          ),
          if (_calOn) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _calBusy ? null : _disableCalendar,
                child: const Text('Oprește'),
              ),
            ),
          ],
        ]),
        const Divider(height: 32),

        // ---------------- Backup ----------------
        Text('Backup', style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            'Automat: Android salvează zilnic evenimentele, notițele și setările în Google Drive '
            '(dacă „Backup Google” e pornit în setările telefonului). Pozele și parola de email nu intră.\n'
            'Complet: un fișier .zip cu tot, inclusiv pozele, salvat unde alegi (ex. Google Drive).',
            style: small),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
              icon: _backupBusy ? _spinner() : const Icon(Icons.save_alt),
              label: const Text('Salvează backup'),
              onPressed: _backupBusy ? null : _export,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.restore),
              label: const Text('Restaurează'),
              onPressed: _backupBusy ? null : _import,
            ),
          ),
        ]),
        const Divider(height: 32),

        // ---------------- Gemini ----------------
        Text('Gemini', style: tt.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.bolt),
          title: const Text('Răspunsuri rapide'),
          subtitle: const Text(
              'Mesajele doar cu text și emailurile merg pe Flash-Lite (de câteva ori mai rapid). '
              'Pozele merg tot pe modelul principal.'),
          value: _fast,
          onChanged: (v) async {
            setState(() => _fast = v);
            final p = await SharedPreferences.getInstance();
            await p.setBool('fast_on', v);
          },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          obscureText: !_showKey,
          decoration: _dec('Cheie API (Google AI Studio)',
              suffix: IconButton(
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showKey = !_showKey),
              )),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _model,
          decoration: _dec('Model',
              helper: 'Poți schimba cu un model mai nou din AI Studio'),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: _saveGemini, child: const Text('Salvează'))),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: _testing ? null : _testGemini,
              child: _testing ? _spinner() : const Text('Testează'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Text(
            'Cheia rămâne doar pe telefon. Textul, pozele și emailurile analizate ajung la Google pentru procesare.',
            style: small),

        // ---------------- Email ----------------
        const Divider(height: 40),
        Text('Email', style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            'Asistentul citește emailurile noi și pune în calendar doar ce ține de filtrul de mai jos.',
            style: small),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Verifică emailul automat'),
          value: _emailOn,
          onChanged: (v) => setState(() => _emailOn = v),
        ),
        if (_emailOn) ...[
          DropdownButtonFormField<int>(
            value: _interval,
            decoration: _dec('Cât de des'),
            items: _intervals.entries
                .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                .toList(),
            onChanged: (v) => setState(() => _interval = v ?? 60),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _addr,
          keyboardType: TextInputType.emailAddress,
          decoration: _dec('Adresă de email'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pass,
          obscureText: !_showPass,
          decoration: _dec('Parolă de aplicație',
              helper:
                  'Gmail: activează Verificarea în 2 pași, apoi creează o parolă la myaccount.google.com/apppasswords. Nu folosi parola normală.',
              suffix: IconButton(
                icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _showPass = !_showPass),
              )),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
              flex: 3,
              child: TextField(
                  controller: _host, decoration: _dec('Server IMAP'))),
          const SizedBox(width: 8),
          Expanded(
              child: TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  decoration: _dec('Port'))),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _filter,
          minLines: 3,
          maxLines: 8,
          decoration: _dec('Ce să caute în emailuri',
              helper: 'Doar emailurile despre asta ajung în calendar. Poți edita textul.'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _kw,
          minLines: 2,
          maxLines: 6,
          decoration: _dec('Cuvinte cheie (filtru local, gratuit)',
              helper: 'Doar emailurile care conțin unul din aceste cuvinte (sau vin de la usv.ro) '
                  'ajung la Gemini. Restul sunt ignorate fără să consume cereri.'),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => setState(() {
              _filter.text = Gemini.defaultEmailFilter;
              _kw.text = EmailConfig.defaultKeywords;
            }),
            child: const Text('Resetează filtrele'),
          ),
        ),
        Row(children: [
          Expanded(
              child: FilledButton(
                  onPressed: _saveEmail, child: const Text('Salvează'))),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: _emailBusy ? null : _testEmail,
              child: const Text('Testează'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          icon: _emailBusy ? _spinner() : const Icon(Icons.sync),
          label: const Text('Verifică acum'),
          onPressed: _emailBusy ? null : _syncNow,
        ),
        const SizedBox(height: 8),
        Text(_status, style: small),

        // ---------------- Notificări ----------------
        const Divider(height: 40),
        Text('Notificări', style: tt.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(_exact ? Icons.alarm_on : Icons.alarm_off,
              color: _exact ? Colors.green : cs.error),
          title: const Text('Alarme exacte'),
          subtitle: Text(_exact
              ? 'Activat — notificările vin la minut.'
              : 'Dezactivat — notificările pot întârzia câteva minute.'),
          trailing: _exact
              ? null
              : TextButton(
                  onPressed: () async {
                    await Notif.requestExact();
                    await Future.delayed(const Duration(seconds: 1));
                    _load();
                  },
                  child: const Text('Permite'),
                ),
        ),
        Text(
            'Dacă notificările sau verificarea emailului nu merg în fundal: Setări telefon → Aplicații → Organizator → Baterie → Fără restricții.',
            style: small),
        const SizedBox(height: 24),
      ]),
    );
  }

  Widget _spinner() => const SizedBox(
      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}
