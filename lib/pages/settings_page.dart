import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai.dart';
import '../ai_summary.dart';
import '../app_settings.dart';
import '../backup.dart';
import '../cal_sync.dart';
import '../db.dart';
import '../hooks.dart';
import '../l10n.dart';
import '../legal.dart';
import '../models.dart';
import '../notifications.dart';
import '../summary.dart';
import 'rules_page.dart';
import 'shifts_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // AI
  AiProvider _prov = AiProvider.gemini;
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _base = TextEditingController();
  bool _showKey = false;
  bool _testing = false;
  bool _fast = true;
  AiPermissions _perms = const AiPermissions();
  bool _aiSummary = false;

  // Organizare
  bool _exact = false;
  bool _summaryOn = true;
  int _summaryMin = 450;
  bool _calOn = false;
  int? _calId;
  String _calName = '';
  bool _calBusy = false;
  bool _backupBusy = false;
  int _ruleCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    _base.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final pr = await SharedPreferences.getInstance();
    final cfg = await AiConfig.load();
    _setCfg(cfg);
    _perms = await AiPermissions.load();
    _aiSummary = await AiSummary.enabled();
    _exact = await Notif.canExact();
    _fast = pr.getBool('fast_on') ?? true;
    _summaryOn = await DailySummary.enabled();
    _summaryMin = await DailySummary.minute();
    _calOn = pr.getBool('cal_sync_on') ?? false;
    _calId = pr.getInt('cal_sync_id');
    _calName = pr.getString('cal_sync_name') ?? '';
    _ruleCount = (await Db.rules()).length;
    if (mounted) setState(() {});
  }

  void _setCfg(AiConfig c) {
    _prov = c.provider;
    _key.text = c.key;
    _model.text = c.model;
    _base.text = c.baseUrl;
  }

  AiConfig get _cfg => AiConfig(_prov, _key.text.trim(), _model.text.trim(), _base.text.trim());

  Future<void> _saveAi() async {
    await _cfg.save();
    _snack(tr('Salvat. Cheia e criptată pe telefon.', 'Saved. The key is encrypted on your phone.'));
  }

  Future<void> _testAi() async {
    setState(() => _testing = true);
    try {
      await _cfg.save();
      await Ai.test(_cfg);
      _snack(tr('Merge! ${_prov.name} răspunde.', 'It works! ${_prov.name} replies.'));
    } catch (e) {
      _snack(tr('Eroare: $e', 'Error: $e'));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _setPerms(AiPermissions p) async {
    setState(() => _perms = p);
    await p.save();
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  InputDecoration _dec(String label, {String? helper, Widget? suffix}) => InputDecoration(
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
        _snack(tr('Fără permisiunea la calendar nu pot sincroniza.',
            'Without calendar permission I cannot sync.'));
        return;
      }
      final cals = await CalSync.calendars();
      if (!mounted) return;
      if (cals.isEmpty) {
        _snack(tr('Nu am găsit niciun calendar în care să pot scrie.', 'No writable calendar found.'));
        return;
      }
      cals.sort((a, b) => (b.isGoogle ? 1 : 0) - (a.isGoogle ? 1 : 0));
      final chosen = await showModalBottomSheet<DeviceCalendar>(
        context: context,
        builder: (c) => SafeArea(
          child: ListView(shrinkWrap: true, children: [
            ListTile(
              title: Text(tr('Alege calendarul', 'Choose the calendar')),
              subtitle: Text(tr('Alege-l pe cel cu adresa ta de Gmail ca să apară în Google Calendar.',
                  'Pick the one with your Gmail address so it shows up in Google Calendar.')),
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
      final pr = await SharedPreferences.getInstance();
      if (_calOn && _calId != null && _calId != chosen.id) {
        await CalSync.removeAll();
      }
      await pr.setBool('cal_sync_on', true);
      await pr.setInt('cal_sync_id', chosen.id);
      await pr.setString('cal_sync_name', chosen.label);
      setState(() {
        _calOn = true;
        _calId = chosen.id;
        _calName = chosen.label;
      });
      final n = await CalSync.syncAll(all: true);
      _snack(tr('Sincronizat: $n elemente trimise în „${chosen.name}”.',
          'Synced: $n items sent to “${chosen.name}”.'));
    } catch (e) {
      _snack(tr('Eroare calendar: $e', 'Calendar error: $e'));
    } finally {
      if (mounted) setState(() => _calBusy = false);
    }
  }

  Future<void> _disableCalendar() async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Oprești sincronizarea?', 'Stop syncing?')),
        content: Text(tr('Vrei să șterg și evenimentele puse de aplicație în Google Calendar?',
            'Should I also delete the events the app put in Google Calendar?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: Text(tr('Le las acolo', 'Keep them'))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: Text(tr('Șterge-le', 'Delete them'))),
        ],
      ),
    );
    if (remove == null) return;
    setState(() => _calBusy = true);
    if (remove) await CalSync.removeAll();
    final pr = await SharedPreferences.getInstance();
    await pr.setBool('cal_sync_on', false);
    if (mounted) setState(() => _calOn = _calBusy = false);
  }

  // ---------------- Backup ----------------

  Future<void> _export() async {
    setState(() => _backupBusy = true);
    try {
      final ok = await Backup.export();
      _snack(ok ? tr('Backup salvat.', 'Backup saved.') : tr('Anulat.', 'Cancelled.'));
    } catch (e) {
      _snack(tr('Eroare backup: $e', 'Backup error: $e'));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _import() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Restaurezi un backup?', 'Restore a backup?')),
        content: Text(tr(
            'Evenimentele, programul recurent și notițele de acum vor fi ÎNLOCUITE cu cele din backup.',
            'Your current events, recurring schedule and notes will be REPLACED by the backup.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Nu', 'No'))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true), child: Text(tr('Restaurează', 'Restore'))),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _backupBusy = true);
    try {
      final ok = await Backup.import();
      _snack(ok ? tr('Backup restaurat.', 'Backup restored.') : tr('Anulat.', 'Cancelled.'));
      await _load();
    } catch (e) {
      _snack(tr('Eroare la restaurare: $e', 'Restore error: $e'));
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  // ---------------- Ștergerea datelor ----------------

  Future<void> _wipe() async {
    final ctrl = TextEditingController();
    final word = tr('ȘTERGE', 'DELETE');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.delete_forever, color: Colors.red),
        title: Text(tr('Ștergi toate datele?', 'Delete all data?')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr(
              'Se șterg definitiv de pe telefon: evenimentele, programul, notițele, pozele, conversația cu asistentul, '
                  'istoricul AI, cheile AI și setările. Nu se poate anula. Fă un backup înainte dacă vrei să le păstrezi.\n\n'
                  'Scrie $word ca să confirmi.',
              'This permanently deletes from your phone: events, schedule, notes, photos, the assistant chat, '
                  'AI history, AI keys and settings. It cannot be undone. Make a backup first if you want to keep them.\n\n'
                  'Type $word to confirm.')),
          const SizedBox(height: 8),
          TextField(controller: ctrl, autofocus: true),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Renunță', 'Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(c, ctrl.text.trim().toUpperCase() == word),
            child: Text(tr('Șterge tot', 'Delete everything')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CalSync.removeAll();
    } catch (_) {}
    await Db.wipe();
    await AiConfig.wipeKeys();
    try {
      final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'poze'));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    final pr = await SharedPreferences.getInstance();
    await pr.clear();
    await Hooks.refresh();
    await L.load();
    _snack(tr('Toate datele au fost șterse.', 'All data was deleted.'));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final small = TextStyle(fontSize: 12, color: cs.outline);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Setări', 'Settings'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        // ---------------- General ----------------
        Text(tr('General', 'General'), style: tt.titleMedium),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: L.setting,
          decoration: _dec(tr('Limbă', 'Language')),
          items: [
            DropdownMenuItem(value: 'system', child: Text(tr('Ca telefonul', 'Same as phone'))),
            const DropdownMenuItem(value: 'ro', child: Text('Română')),
            const DropdownMenuItem(value: 'en', child: Text('English')),
          ],
          onChanged: (v) async {
            await L.set(v ?? 'system');
            await Hooks.refresh();
          },
        ),
        const SizedBox(height: 12),
        SegmentedButton<ThemeMode>(
          segments: [
            ButtonSegment(
                value: ThemeMode.system,
                icon: const Icon(Icons.brightness_auto),
                label: Text(tr('Sistem', 'System'))),
            ButtonSegment(
                value: ThemeMode.light,
                icon: const Icon(Icons.light_mode),
                label: Text(tr('Luminoasă', 'Light'))),
            ButtonSegment(
                value: ThemeMode.dark,
                icon: const Icon(Icons.dark_mode),
                label: Text(tr('Întunecată', 'Dark'))),
          ],
          showSelectedIcon: false,
          selected: {AppSettings.theme.value},
          onSelectionChanged: (s) => AppSettings.setTheme(s.first),
        ),
        const Divider(height: 32),

        // ---------------- Organizare ----------------
        Text(tr('Organizare', 'Organization'), style: tt.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.repeat),
          title: Text(tr('Program recurent', 'Recurring schedule')),
          subtitle: Text(_ruleCount == 0
              ? tr('Facultate, job… pe săptămâni pare / impare', 'School, work… on even / odd weeks')
              : tr('$_ruleCount reguli · săptămâni pare / impare', '$_ruleCount rules · even / odd weeks')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const RulesPage()));
            _load();
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.work_history_outlined),
          title: Text(tr('Ture și șabloane de tură', 'Shifts and shift templates')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ShiftsPage())),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.wb_sunny_outlined),
          title: Text(tr('Rezumatul zilei (notificare)', 'Daily summary (notification)')),
          subtitle: Text(_summaryOn
              ? tr('În fiecare dimineață la ${Rule.fmtMin(_summaryMin)}',
                  'Every morning at ${Rule.fmtMin(_summaryMin)}')
              : tr('Oprit', 'Off')),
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
              label: Text(tr('Schimbă ora (${Rule.fmtMin(_summaryMin)})',
                  'Change time (${Rule.fmtMin(_summaryMin)})')),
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
        Text(
            tr('Widgetul de pe ecranul principal arată programul de azi și de mâine. Îl adaugi ținând apăsat pe ecranul principal → Widgeturi → Organizator.',
                'The home-screen widget shows today and tomorrow. Add it by long-pressing the home screen → Widgets → Organizator.'),
            style: small),
        const Divider(height: 32),

        // ---------------- Asistent AI ----------------
        Text(tr('Asistent AI (cheia ta)', 'AI assistant (your key)'), style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            tr('Aplicația e gratuită și nu are server propriu de AI. Dacă vrei asistentul, rezumatul AI sau importul cu AI, '
                    'pune cheia ta de la un furnizor. Cheia stă criptat doar pe telefon.',
                'The app is free and has no AI server of its own. To use the assistant, the AI summary or AI import, '
                    'add your own key from a provider. The key is stored encrypted on your phone only.'),
            style: small),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _prov.id,
          decoration: _dec(tr('Furnizor', 'Provider')),
          items: [
            for (final x in AiProvider.all) DropdownMenuItem(value: x.id, child: Text(x.name))
          ],
          onChanged: (v) async {
            final c = await AiConfig.loadFor(AiProvider.byId(v));
            setState(() => _setCfg(c));
          },
        ),
        const SizedBox(height: 12),
        if (_prov.needsBaseUrl) ...[
          TextField(
            controller: _base,
            keyboardType: TextInputType.url,
            decoration: _dec(tr('Adresa serverului', 'Server address'),
                helper: tr('Ex. http://192.168.1.10:11434 (calculatorul cu Ollama, în aceeași rețea Wi-Fi)',
                    'E.g. http://192.168.1.10:11434 (the computer running Ollama, same Wi-Fi)')),
          ),
          const SizedBox(height: 12),
        ],
        if (_prov.needsKey || _prov.id == 'ollama') ...[
          TextField(
            controller: _key,
            obscureText: !_showKey,
            decoration: _dec(
                _prov.needsKey ? tr('Cheie API', 'API key') : tr('Cheie API (opțional)', 'API key (optional)'),
                helper: _prov.needsKey ? _prov.keyHelp : null,
                suffix: IconButton(
                  icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _showKey = !_showKey),
                )),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _model,
          decoration: _dec(tr('Model', 'Model'),
              helper: tr('Implicit: ${_prov.defaultModel}. Poți pune orice model pe care îl are contul tău.',
                  'Default: ${_prov.defaultModel}. You can use any model your account has.')),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: FilledButton(onPressed: _saveAi, child: Text(tr('Salvează', 'Save')))),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton(
              onPressed: _testing ? null : _testAi,
              child: _testing ? _spinner() : Text(tr('Testează', 'Test')),
            ),
          ),
        ]),
        if (_prov.id == 'gemini')
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.bolt),
            title: Text(tr('Răspunsuri rapide', 'Fast replies')),
            subtitle: Text(tr('Mesajele doar cu text merg pe Flash-Lite (mai rapid).',
                'Text-only messages use Flash-Lite (faster).')),
            value: _fast,
            onChanged: (v) async {
              setState(() => _fast = v);
              (await SharedPreferences.getInstance()).setBool('fast_on', v);
            },
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.auto_awesome),
          title: Text(tr('Rezumat AI în widget și dimineața', 'AI summary in the widget and in the morning')),
          subtitle: Text(tr('Câteva propoziții despre ziua ta, scrise de AI (folosește cheia ta).',
              'A few sentences about your day, written by AI (uses your key).')),
          value: _aiSummary,
          onChanged: (v) async {
            setState(() => _aiSummary = v);
            await AiSummary.setEnabled(v);
            if (v) {
              try {
                await AiSummary.generateIfNeeded(force: true);
              } catch (e) {
                _snack(tr('Rezumatul AI n-a mers: $e', 'AI summary failed: $e'));
              }
            }
            await Hooks.refresh();
          },
        ),
        const SizedBox(height: 8),
        Text(tr('Ce are voie AI-ul să facă', 'What the AI may do'), style: tt.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tr('Să citească programul și notițele', 'Read the schedule and notes')),
          subtitle: Text(tr('Necesar ca să răspundă la întrebări.', 'Needed to answer questions.')),
          value: true,
          onChanged: null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tr('Să adauge evenimente, notițe, program', 'Add events, notes, schedule')),
          value: _perms.add,
          onChanged: (v) => _setPerms(AiPermissions(
              add: v, edit: _perms.edit, delete: _perms.delete, confirm: _perms.confirm)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tr('Să modifice (mută ore, sare zile)', 'Edit (move times, skip days)')),
          value: _perms.edit,
          onChanged: (v) => _setPerms(AiPermissions(
              add: _perms.add, edit: v, delete: _perms.delete, confirm: _perms.confirm)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tr('Să șteargă', 'Delete')),
          value: _perms.delete,
          onChanged: (v) => _setPerms(AiPermissions(
              add: _perms.add, edit: _perms.edit, delete: v, confirm: _perms.confirm)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(tr('Cere confirmare înainte de ștergeri sau modificări mari',
              'Ask before deletions or big changes')),
          value: _perms.confirm,
          onChanged: (v) => _setPerms(AiPermissions(
              add: _perms.add, edit: _perms.edit, delete: _perms.delete, confirm: v)),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.history),
          title: Text(tr('Istoricul acțiunilor AI', 'AI action history')),
          subtitle: Text(tr('Orice acțiune se poate anula din conversație (butonul Anulează).',
              'Every action can be undone from the chat (Undo button).')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AiHistoryPage())),
        ),
        Text(
            tr('Ce trimiți asistentului (text, poze, programul relevant) ajunge la furnizorul ales (${_prov.name}) și se aplică regulile lui.',
                'What you send to the assistant (text, photos, the relevant schedule) goes to the chosen provider (${_prov.name}) under its terms.'),
            style: small),
        const Divider(height: 32),

        // ---------------- Google Calendar ----------------
        Text('Google Calendar', style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            tr('Trimite evenimentele și programul recurent în calendarul de pe telefon (ex. contul Google), '
                    'ca să le vezi și pe laptop. Sens unic: din aplicație spre calendar.',
                'Sends events and the recurring schedule to a calendar on your phone (e.g. your Google account), '
                    'so you can see them on your laptop too. One way: from the app to the calendar.'),
            style: small),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(_calOn ? Icons.cloud_done : Icons.cloud_off_outlined,
              color: _calOn ? Colors.green : null),
          title: Text(_calOn ? tr('Activ', 'On') : tr('Oprit', 'Off')),
          subtitle: _calOn ? Text(_calName) : null,
          trailing: _calBusy ? _spinner() : null,
        ),
        Row(children: [
          Expanded(
            child: FilledButton.tonal(
              onPressed: _calBusy ? null : _chooseCalendar,
              child: Text(_calOn ? tr('Schimbă / resincronizează', 'Change / resync') : tr('Activează', 'Turn on')),
            ),
          ),
          if (_calOn) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: _calBusy ? null : _disableCalendar,
                child: Text(tr('Oprește', 'Turn off')),
              ),
            ),
          ],
        ]),
        const Divider(height: 32),

        // ---------------- Backup ----------------
        Text(tr('Backup și export', 'Backup & export'), style: tt.titleMedium),
        const SizedBox(height: 4),
        Text(
            tr('Un fișier .zip cu toate datele tale (inclusiv pozele), salvat unde alegi (ex. Google Drive). '
                    'E și exportul datelor tale. Cheile AI nu intră în backup.',
                'A .zip file with all your data (photos included), saved wherever you choose (e.g. Google Drive). '
                    'It is also your data export. AI keys are not included.'),
            style: small),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
              icon: _backupBusy ? _spinner() : const Icon(Icons.save_alt),
              label: Text(tr('Salvează backup', 'Save backup')),
              onPressed: _backupBusy ? null : _export,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.restore),
              label: Text(tr('Restaurează', 'Restore')),
              onPressed: _backupBusy ? null : _import,
            ),
          ),
        ]),
        const Divider(height: 32),

        // ---------------- Notificări ----------------
        Text(tr('Notificări', 'Notifications'), style: tt.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(_exact ? Icons.alarm_on : Icons.alarm_off,
              color: _exact ? Colors.green : cs.error),
          title: Text(tr('Alarme exacte', 'Exact alarms')),
          subtitle: Text(_exact
              ? tr('Activat — notificările vin la minut.', 'On — notifications arrive on time.')
              : tr('Dezactivat — notificările pot întârzia câteva minute.',
                  'Off — notifications may be a few minutes late.')),
          trailing: _exact
              ? null
              : TextButton(
                  onPressed: () async {
                    await Notif.requestExact();
                    await Future.delayed(const Duration(seconds: 1));
                    _load();
                  },
                  child: Text(tr('Permite', 'Allow')),
                ),
        ),
        Text(
            tr('Dacă notificările nu vin în fundal: Setări telefon → Aplicații → Organizator → Baterie → Fără restricții.',
                'If notifications do not arrive in the background: phone Settings → Apps → Organizator → Battery → Unrestricted.'),
            style: small),
        const Divider(height: 32),

        // ---------------- Despre ----------------
        Text(tr('Despre și confidențialitate', 'About & privacy'), style: tt.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.description_outlined),
          title: Text(tr('Termeni și condiții', 'Terms and conditions')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LegalPage(terms: true))),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.privacy_tip_outlined),
          title: Text(tr('Politica de confidențialitate', 'Privacy policy')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LegalPage(terms: false))),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_forever, color: Colors.red),
          title: Text(tr('Șterge toate datele', 'Delete all data'), style: const TextStyle(color: Colors.red)),
          subtitle: Text(tr('Evenimente, notițe, poze, chei AI, setări.', 'Events, notes, photos, AI keys, settings.')),
          onTap: _wipe,
        ),
        const SizedBox(height: 8),
        Text('Organizator · ${Legal.contact}', style: small),
        const SizedBox(height: 24),
      ]),
    );
  }

  Widget _spinner() =>
      const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}

/// Tot ce a făcut asistentul AI, cu data.
class AiHistoryPage extends StatefulWidget {
  const AiHistoryPage({super.key});
  @override
  State<AiHistoryPage> createState() => _AiHistoryPageState();
}

class _AiHistoryPageState extends State<AiHistoryPage> {
  List<(DateTime, String)>? _log;

  @override
  void initState() {
    super.initState();
    Db.aiLog().then((l) => setState(() => _log = l));
  }

  @override
  Widget build(BuildContext context) {
    final log = _log;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Istoric AI', 'AI history')), actions: [
        if (log != null && log.isNotEmpty)
          IconButton(
            tooltip: tr('Golește istoricul', 'Clear history'),
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () async {
              await Db.clearAiLog();
              setState(() => _log = []);
            },
          ),
      ]),
      body: log == null
          ? const Center(child: CircularProgressIndicator())
          : log.isEmpty
              ? Center(child: Text(tr('Asistentul n-a făcut încă nimic.', 'The assistant has not done anything yet.')))
              : ListView(children: [
                  for (final (t, text) in log)
                    ListTile(
                      title: Text(text),
                      subtitle: Text(DateFormat('d MMM yyyy, HH:mm', L.loc).format(t)),
                    ),
                ]),
    );
  }
}
