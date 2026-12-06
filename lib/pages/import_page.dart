import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../agenda.dart';
import '../ai.dart';
import '../db.dart';
import '../l10n.dart';
import '../models.dart';
import '../ocr/ocr.dart';
import '../ocr/schedule_parser.dart';
import '../photos.dart';

/// Import de orar / program de ture dintr-o poză: OCR pe telefon + reguli (fără AI),
/// apoi un ecran în care utilizatorul verifică și corectează totul înainte de salvare.
class ImportPage extends StatefulWidget {
  final ParseMode mode;
  const ImportPage({super.key, this.mode = ParseMode.auto});
  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  late ParseMode _mode = widget.mode;
  String? _photo;
  String _text = '';
  List<ParsedItem> _items = [];
  bool _busy = false;
  bool _aiBusy = false;
  DateTime? _until;

  String _modeLabel(ParseMode m) => switch (m) {
        ParseMode.auto => tr('Automat', 'Auto'),
        ParseMode.timetable => tr('Orar', 'Timetable'),
        ParseMode.shifts => tr('Ture', 'Shifts'),
      };

  Future<void> _pick() async {
    final list = await Photos.pick(context);
    if (list.isEmpty) return;
    setState(() {
      _photo = list.first;
      _busy = true;
      _items = [];
      _text = '';
    });
    try {
      final (text, lines) = await Ocr.read(_photo!);
      _text = text;
      _parse(lines);
    } catch (e) {
      _snack(tr('Nu am putut citi poza: $e', 'Could not read the photo: $e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<OcrLine> _lastLines = [];

  void _parse(List<OcrLine> lines) {
    _lastLines = lines;
    _items = ScheduleParser.parse(lines,
        mode: _mode, defaultTitle: _mode == ParseMode.shifts ? tr('Tură', 'Shift') : tr('Activitate', 'Activity'));
  }

  /// Când regulile nu înțeleg poza: o trimitem la AI (cu cheia proprie).
  Future<void> _tryAi() async {
    final cfg = await AiConfig.load();
    if (!cfg.ready) {
      _snack(tr('Pune o cheie AI în Setări → Asistent AI ca să folosești varianta cu AI.',
          'Add an AI key in Settings → AI assistant to use the AI option.'));
      return;
    }
    if (_photo == null) return;
    setState(() => _aiBusy = true);
    try {
      final raw = await Ai.complete(
        cfg,
        system: 'You read photos of class timetables and work shift schedules and return JSON only: '
            '{"items":[{"title":"subject or shift name (with type, teacher, room if visible)",'
            '"weekday":1-7 or null,"date":"YYYY-MM-DD" or null,"start":"HH:MM","end":"HH:MM",'
            '"parity":"all"|"even"|"odd","category":"job"|"master"|"altele"}]}. '
            'Use "weekday" for weekly repeating items and "date" for one-off items. '
            'Today is ${DateFormat('yyyy-MM-dd').format(DateTime.now())}.',
        text: _mode == ParseMode.shifts
            ? 'This is a work shift schedule.'
            : 'Extract every activity.',
        images: [_photo!],
      );
      final m = jsonDecode(Ai.extractJson(raw)) as Map<String, dynamic>;
      final out = <ParsedItem>[];
      int? hm(dynamic v) {
        final mm = RegExp(r'(\d{1,2}):(\d{2})').firstMatch('$v');
        return mm == null ? null : int.parse(mm.group(1)!) * 60 + int.parse(mm.group(2)!);
      }

      for (final x in (m['items'] as List? ?? [])) {
        if (x is! Map) continue;
        final s = hm(x['start']);
        var e = hm(x['end']);
        if (s == null || e == null) continue;
        if (e <= s) e += 1440;
        final date = x['date'] is String ? DateTime.tryParse(x['date']) : null;
        final wd = int.tryParse('${x['weekday']}');
        if (date == null && (wd == null || wd < 1 || wd > 7)) continue;
        final par = '${x['parity']}'.toLowerCase();
        final cat = '${x['category']}';
        out.add(ParsedItem(
          title: '${x['title'] ?? ''}'.trim().isEmpty ? tr('Activitate', 'Activity') : '${x['title']}'.trim(),
          weekday: date == null ? wd! : 0,
          date: date,
          startMin: s,
          endMin: e,
          parity: par.startsWith('even') ? 1 : par.startsWith('odd') ? 2 : 0,
          category: categories.containsKey(cat) ? cat : 'altele',
        ));
      }
      setState(() => _items = out);
      if (out.isEmpty) _snack(tr('Nici AI-ul n-a găsit activități.', 'The AI found no activities either.'));
    } catch (e) {
      _snack(tr('Eroare AI: $e', 'AI error: $e'));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  String _dayName(int wd) => DateFormat('EEEE', L.loc).format(DateTime(2024, 1, wd)); // 1 ian 2024 = luni

  String _subtitle(ParsedItem it) {
    final when = it.date != null ? DateFormat('EEE d MMM', L.loc).format(it.date!) : _dayName(it.weekday);
    final par = it.parity == 1
        ? ' · ${tr('săpt. pare', 'even weeks')}'
        : it.parity == 2
            ? ' · ${tr('săpt. impare', 'odd weeks')}'
            : '';
    final rep = it.recurring ? ' · ${tr('săptămânal', 'weekly')}' : '';
    return '$when · ${Rule.fmtMin(it.startMin % 1440)}–${Rule.fmtMin(it.endMin % 1440)}$par$rep';
  }

  Future<void> _edit(ParsedItem it) async {
    final title = TextEditingController(text: it.title);
    var wd = it.weekday == 0 ? (it.date?.weekday ?? 1) : it.weekday;
    var date = it.date;
    var recurring = it.recurring;
    var s = it.startMin % 1440;
    var e = it.endMin % 1440;
    var parity = it.parity;
    var cat = it.category;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr('Verifică activitatea', 'Check the activity')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: title,
                  decoration: InputDecoration(labelText: tr('Titlu', 'Title'))),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Se repetă săptămânal', 'Repeats weekly')),
                value: recurring,
                onChanged: (v) => set(() {
                  recurring = v;
                  if (!v) date ??= DateUtils.dateOnly(DateTime.now());
                }),
              ),
              if (recurring)
                DropdownButtonFormField<int>(
                  value: wd,
                  decoration: InputDecoration(labelText: tr('Ziua', 'Day')),
                  items: [
                    for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text(_dayName(i)))
                  ],
                  onChanged: (v) => set(() => wd = v ?? 1),
                )
              else
                OutlinedButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(DateFormat('EEE d MMM yyyy', L.loc).format(date!)),
                  onPressed: () async {
                    final d = await showDatePicker(
                        context: c,
                        initialDate: date!,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2035));
                    if (d != null) set(() => date = d);
                  },
                ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(
                          context: c, initialTime: TimeOfDay(hour: s ~/ 60, minute: s % 60));
                      if (t != null) set(() => s = t.hour * 60 + t.minute);
                    },
                    child: Text(Rule.fmtMin(s)),
                  ),
                ),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–')),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(
                          context: c, initialTime: TimeOfDay(hour: e ~/ 60, minute: e % 60));
                      if (t != null) set(() => e = t.hour * 60 + t.minute);
                    },
                    child: Text(Rule.fmtMin(e)),
                  ),
                ),
              ]),
              if (recurring) ...[
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 0, label: Text(tr('Toate', 'All'))),
                    ButtonSegment(value: 1, label: Text(tr('Pare', 'Even'))),
                    ButtonSegment(value: 2, label: Text(tr('Impare', 'Odd'))),
                  ],
                  selected: {parity},
                  onSelectionChanged: (v) => set(() => parity = v.first),
                ),
              ],
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: categories.containsKey(cat) ? cat : 'altele',
                decoration: InputDecoration(labelText: tr('Categorie', 'Category')),
                items: [
                  for (final c in categories.entries) DropdownMenuItem(value: c.key, child: Text(c.value))
                ],
                onChanged: (v) => set(() => cat = v ?? 'altele'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Renunță', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Gata', 'Done'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() {
      it
        ..title = title.text.trim().isEmpty ? it.title : title.text.trim()
        ..weekday = recurring ? wd : 0
        ..date = recurring ? null : date
        ..startMin = s
        ..endMin = e <= s ? e + 1440 : e
        ..parity = recurring ? parity : 0
        ..category = cat;
    });
  }

  Future<void> _save() async {
    final chosen = _items.where((i) => i.include).toList();
    if (chosen.isEmpty) return;
    setState(() => _busy = true);
    // Aceeași activitate (titlu + oră + paritate) în mai multe zile → o singură regulă.
    final groups = <String, Rule>{};
    var events = 0;
    for (final it in chosen) {
      if (it.recurring) {
        final k = '${it.title}|${it.startMin}|${it.endMin}|${it.parity}|${it.category}';
        final r = groups[k];
        if (r != null) {
          r.days |= 1 << (it.weekday - 1);
        } else {
          groups[k] = Rule(
            title: it.title,
            category: it.category,
            days: 1 << (it.weekday - 1),
            parity: it.parity,
            startMin: it.startMin % 1440,
            endMin: it.endMin % 1440,
            until: _until,
          );
        }
      } else {
        final d = it.date!;
        final start = DateTime(d.year, d.month, d.day).add(Duration(minutes: it.startMin));
        await Db.save(Event(
          title: it.title,
          start: start,
          end: start.add(Duration(minutes: it.endMin - it.startMin)),
          category: it.category,
          source: it.category == 'job' ? 'tura' : 'import',
        ));
        events++;
      }
    }
    for (final r in groups.values) {
      await Db.saveRule(r);
    }
    // Câte conflicte apar în următoarele 30 de zile.
    final today = DateUtils.dateOnly(DateTime.now());
    final all = await Agenda.range(today, today.add(const Duration(days: 30)));
    final clashes = Agenda.allConflicts(all).length;
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 6),
      content: Text(tr(
          'Salvat: ${groups.length} activități săptămânale și $events evenimente.'
              '${clashes > 0 ? ' ⚠️ $clashes suprapuneri în următoarele 30 de zile.' : ''}',
          'Saved: ${groups.length} weekly activities and $events events.'
              '${clashes > 0 ? ' ⚠️ $clashes overlaps in the next 30 days.' : ''}')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final anyRecurring = _items.any((i) => i.recurring && i.include);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Import din poză', 'Import from photo'))),
      bottomNavigationBar: _items.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.check),
                  label: Text(tr('Adaugă ${_items.where((i) => i.include).length} în calendar',
                      'Add ${_items.where((i) => i.include).length} to calendar')),
                  onPressed: _busy ? null : _save,
                ),
              ),
            ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(tr('Ce fel de poză e?', 'What kind of photo is it?'),
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        SegmentedButton<ParseMode>(
          segments: [
            for (final m in ParseMode.values) ButtonSegment(value: m, label: Text(_modeLabel(m)))
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() {
            _mode = s.first;
            if (_lastLines.isNotEmpty) _parse(_lastLines);
          }),
        ),
        const SizedBox(height: 6),
        Text(
          tr('Merge cu orare tipărite (tabel cu zilele pe coloane sau pe rânduri), liste de tipul '
              '„Luni 08:00–10:00 Matematică” și programe de ture cu date („12.12 09:40–17:00”). '
              'Textul e citit pe telefon, fără internet.',
              'Works with printed timetables (days as columns or rows), lists like '
              '“Monday 08:00–10:00 Maths” and shift rosters with dates (“12.12 09:40–17:00”). '
              'Text is read on your phone, offline.'),
          style: TextStyle(fontSize: 12, color: cs.outline),
        ),
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          icon: _busy ? _spinner() : const Icon(Icons.document_scanner_outlined),
          label: Text(_photo == null ? tr('Alege sau fă o poză', 'Pick or take a photo') : tr('Altă poză', 'Another photo')),
          onPressed: _busy ? null : _pick,
        ),
        if (_photo != null) ...[
          const SizedBox(height: 12),
          Center(child: PhotoThumb(_photo!, size: 140)),
        ],
        if (_photo != null && !_busy && _items.isEmpty) ...[
          const SizedBox(height: 16),
          Text(
              tr('Nu am recunoscut nicio activitate cu zi și oră în poza asta.',
                  'I could not find any activity with a day and time in this photo.'),
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: _aiBusy ? _spinner() : const Icon(Icons.auto_awesome),
            label: Text(tr('Încearcă cu AI (cheia ta)', 'Try with AI (your key)')),
            onPressed: _aiBusy ? null : _tryAi,
          ),
          if (_text.trim().isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(tr('Textul citit din poză', 'Text read from the photo')),
              children: [SelectableText(_text)],
            ),
        ],
        if (_lastLines.isNotEmpty && !_busy)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(tr('Ce a citit telefonul din poză (pentru depanare)', 'What the phone read (for debugging)'),
                style: const TextStyle(fontSize: 13)),
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('Copiază', 'Copy')),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _debugText()));
                    _snack(tr('Copiat.', 'Copied.'));
                  },
                ),
              ),
              SelectableText(_debugText(), style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
            ],
          ),
        if (_items.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: Text(tr('Am găsit ${_items.length}. Atinge ca să corectezi.',
                  'Found ${_items.length}. Tap to fix.'),
                  style: Theme.of(context).textTheme.titleSmall),
            ),
            TextButton(
              onPressed: _aiBusy ? null : _tryAi,
              child: Text(tr('Refă cu AI', 'Redo with AI')),
            ),
          ]),
          for (final it in _items)
            Card(
              child: ListTile(
                leading: Checkbox(
                    value: it.include, onChanged: (v) => setState(() => it.include = v ?? true)),
                title: Text(it.title),
                subtitle: Text(_subtitle(it)),
                trailing: CircleAvatar(radius: 6, backgroundColor: catColor(it.category)),
                onTap: () => _edit(it),
              ),
            ),
          if (anyRecurring)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_available),
              title: Text(tr('Activitățile săptămânale țin până la', 'Weekly activities last until')),
              subtitle: Text(_until == null
                  ? tr('oricând (fără sfârșit)', 'no end date')
                  : DateFormat('d MMMM yyyy', L.loc).format(_until!)),
              onTap: () async {
                final d = await showDatePicker(
                    context: context,
                    initialDate: _until ?? DateTime.now().add(const Duration(days: 90)),
                    firstDate: DateTime.now(),
                    lastDate: DateTime(2035));
                setState(() => _until = d);
              },
            ),
        ],
      ]),
    );
  }

  /// Rândurile recunoscute, cu poziția lor (x, y, lățime, înălțime), ca să poată fi trimise la depanare.
  String _debugText() => _lastLines
      .map((l) => '${l.cx.round()},${l.cy.round()},${(l.right - l.left).round()},${l.height.round()}\t${l.text}')
      .join('\n');

  Widget _spinner() => const SizedBox(
      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2));
}
