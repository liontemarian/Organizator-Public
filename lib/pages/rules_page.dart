import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../agenda.dart';
import '../db.dart';
import '../gemini.dart';
import '../l10n.dart';
import '../ocr/schedule_parser.dart';
import 'import_page.dart';
import '../models.dart';

/// Lista regulilor de program recurent + setarea săptămânii pare/impare.
class RulesPage extends StatefulWidget {
  const RulesPage({super.key});
  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  List<Rule> _rules = [];
  bool? _thisWeekEven;

  @override
  void initState() {
    super.initState();
    Db.changed.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Db.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final r = await Db.rules();
    final p = await Parity.load();
    if (mounted) {
      setState(() {
        _rules = r;
        _thisWeekEven = p.isEven(DateTime.now());
      });
    }
  }

  /// Import din text JSON (ex. orar pregătit de Claude sau exportat).
  Future<void> _import() async {
    final ctrl = TextEditingController();
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if ((clip?.text ?? '').contains('"rules"') || (clip?.text ?? '').trimLeft().startsWith('[')) {
      ctrl.text = clip!.text!;
    }
    if (!mounted) return;
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Importă program (text)', 'Import schedule (text)')),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctrl,
            maxLines: 10,
            minLines: 5,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: InputDecoration(
                hintText: tr('Lipește aici textul cu programul (JSON)', 'Paste the schedule text (JSON) here'),
                border: const OutlineInputBorder()),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Renunță', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: Text(tr('Continuă', 'Continue'))),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;

    final List<Rule> rules = [];
    bool? weekEven;
    try {
      final d = jsonDecode(text.trim());
      final Map<String, dynamic> top = d is Map<String, dynamic> ? d : {'rules': d};
      final par = (top['this_week_parity'] ?? '').toString().toLowerCase();
      if (par.startsWith('par') || par.startsWith('even')) weekEven = true;
      if (par.startsWith('impar') || par.startsWith('odd')) weekEven = false;
      for (final x in (top['rules'] as List? ?? [])) {
        if (x is! Map) continue;
        final m = Map<String, dynamic>.from(x);
        // Valori comune puse o singură dată, la nivelul de sus.
        for (final k in ['until', 'from', 'skip', 'category', 'priority']) {
          if (!m.containsKey(k) && top.containsKey(k)) m[k] = top[k];
        }
        final r = Gemini.parseRule(m);
        if (r != null) rules.add(r);
      }
    } catch (e) {
      _snack(tr('Textul nu e valid: $e', 'The text is not valid: $e'));
      return;
    }
    if (rules.isEmpty) {
      _snack(tr('N-am găsit nicio regulă în text.', 'No rules found in the text.'));
      return;
    }

    // Evenimentele individuale de facultate puse din chat care se suprapun cu noul program.
    final today = DateUtils.dateOnly(DateTime.now());
    var last = today.add(const Duration(days: 120));
    for (final r in rules) {
      if (r.until != null && r.until!.isAfter(last)) last = r.until!;
    }
    final parity = weekEven == null
        ? await Parity.load()
        : Parity(Parity.mondayOf(DateTime.now()), weekEven);
    final occ = Agenda.occurrences(rules, parity, today, last.add(const Duration(days: 1)));
    final dupes = (await Db.range(today, last.add(const Duration(days: 1))))
        .where((e) =>
            (e.source == 'chat' || e.source == 'email') &&
            e.category == 'master' &&
            occ.any((o) => o.overlaps(e)))
        .toList();

    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Import ${rules.length} reguli', 'Import ${rules.length} rules')),
        content: SingleChildScrollView(
          child: Text([
            for (final r in rules) '• ${r.title} — ${r.daysLabel} ${r.timeLabel}, ${r.parityLabel}',
            if (weekEven != null)
              tr('\nSăptămâna aceasta va fi setată ca ${weekEven ? 'pară' : 'impară'}.',
                  '\nThis week will be set as ${weekEven ? 'even' : 'odd'}.'),
            if (dupes.isNotEmpty)
              tr('\nAm găsit ${dupes.length} evenimente puse separat care se suprapun cu acest program.',
                  '\nFound ${dupes.length} separate events that overlap this schedule.'),
          ].join('\n')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Renunță', 'Cancel'))),
          if (dupes.isNotEmpty)
            TextButton(onPressed: () => Navigator.pop(c, 'keep'), child: Text(tr('Importă doar', 'Import only'))),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'clean'),
            child: Text(dupes.isEmpty ? tr('Importă', 'Import') : tr('Importă și șterge dublurile', 'Import and remove duplicates')),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (weekEven != null) await Parity.setCurrent(weekEven);
    for (final r in rules) {
      await Db.saveRule(r);
    }
    if (choice == 'clean') {
      for (final e in dupes) {
        await Db.delete(e);
      }
    }
    _snack(tr('Am adăugat ${rules.length} reguli', 'Added ${rules.length} rules') +
        (choice == 'clean' && dupes.isNotEmpty
            ? tr(' și am șters ${dupes.length} dubluri', ' and removed ${dupes.length} duplicates')
            : '') +
        '.');
    await _load();
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void _open(Rule? r) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => RuleEditPage(rule: r)));

  Future<void> _deleteAll() async {
    final all = await Db.rules();
    if (all.isEmpty || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Ștergi tot programul recurent?', 'Delete the whole recurring schedule?')),
        content: Text(tr(
            'Se șterg toate cele ${all.length} reguli (cursuri, ture recurente). Evenimentele puse separat rămân.',
            'All ${all.length} rules (classes, recurring shifts) are deleted. Single events stay.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Nu', 'No'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Șterge tot', 'Delete all'))),
        ],
      ),
    );
    if (ok != true) return;
    for (final r in all) {
      await Db.deleteRule(r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Program recurent', 'Recurring schedule')), actions: [
        IconButton(
          tooltip: tr('Import din poză', 'Import from photo'),
          icon: const Icon(Icons.document_scanner_outlined),
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const ImportPage(mode: ParseMode.timetable))),
        ),
        IconButton(
          tooltip: tr('Importă program (text)', 'Import schedule (text)'),
          icon: const Icon(Icons.download),
          onPressed: _import,
        ),
        IconButton(
          tooltip: tr('Șterge tot programul recurent', 'Delete the whole recurring schedule'),
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: _deleteAll,
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(null),
        icon: const Icon(Icons.add),
        label: Text(tr('Regulă nouă', 'New rule')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Săptămâna aceasta este:', 'This week is:'),
                      style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(value: true, label: Text(tr('Pară', 'Even'))),
                      ButtonSegment(value: false, label: Text(tr('Impară', 'Odd'))),
                    ],
                    selected: {if (_thisWeekEven != null) _thisWeekEven!},
                    emptySelectionAllowed: true,
                    onSelectionChanged: (s) async {
                      if (s.isEmpty) return;
                      await Parity.setCurrent(s.first);
                      Db.changed.value++;
                      await _load();
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    tr('Săptămânile următoare alternează automat. Setează o singură dată, '
                        'după cum numărați la job / facultate.',
                        'Following weeks alternate automatically. Set it once, the way your job / school counts.'),
                    style: TextStyle(fontSize: 12, color: cs.outline),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_rules.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                tr(
                    'Adaugă programul fix, de exemplu:\n'
                        '• Job — L–V 10:00–16:00 — în fiecare săptămână\n'
                        '• Facultate — L–V 16:00–20:00\n'
                        '• Job weekend — S–D 10:00–22:00 — doar săptămânile pare\n\n'
                        'Sau importă orarul dintr-o poză (butonul de sus).',
                    'Add your fixed schedule, for example:\n'
                        '• Work — Mon–Fri 10:00–16:00 — every week\n'
                        '• School — Mon–Fri 16:00–20:00\n'
                        '• Weekend job — Sat–Sun 10:00–22:00 — even weeks only\n\n'
                        'Or import your timetable from a photo (button at the top).'),
                style: TextStyle(color: cs.outline),
              ),
            ),
          for (final r in _rules)
            Card(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor:
                      catColor(r.category).withValues(alpha: r.active ? 1 : 0.3),
                  child: const Icon(Icons.repeat, color: Colors.white, size: 20),
                ),
                title: Text(r.title,
                    style: TextStyle(
                        decoration: r.active ? null : TextDecoration.lineThrough)),
                subtitle: Text(
                    '${r.daysLabel} · ${r.timeLabel} · ${r.parityLabel}'
                    '${r.skip.isNotEmpty ? ' · ${r.skip.length} ${tr('zile sărite', 'skipped days')}' : ''}'
                    '${r.until != null ? ' · ${tr('până pe', 'until')} ${DateFormat('d MMM', L.loc).format(r.until!)}' : ''}'),
                trailing: Switch(
                  value: r.active,
                  onChanged: (v) async {
                    r.active = v;
                    await Db.saveRule(r);
                  },
                ),
                onTap: () => _open(r),
              ),
            ),
        ],
      ),
    );
  }
}

class RuleEditPage extends StatefulWidget {
  final Rule? rule;
  const RuleEditPage({super.key, this.rule});
  @override
  State<RuleEditPage> createState() => _RuleEditPageState();
}

class _RuleEditPageState extends State<RuleEditPage> {
  late final TextEditingController _title;
  late String _cat;
  late int _days;
  late int _parity;
  late int _start;
  late int _end;
  late bool _prio;
  late int _rem;
  DateTime? _from;
  DateTime? _until;
  late List<String> _skip;

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    _title = TextEditingController(text: r?.title ?? '');
    _cat = r?.category ?? 'job';
    _days = r?.days ?? 0x1F;
    _parity = r?.parity ?? 0;
    _start = r?.startMin ?? 600;
    _end = r?.endMin ?? 960;
    _prio = r?.priority ?? false;
    _rem = r?.reminderMinutes ?? 30;
    if (!reminderOptions.containsKey(_rem)) _rem = 30;
    _from = r?.from;
    _until = r?.until;
    _skip = List.of(r?.skip ?? <String>[]);
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<int?> _pickTime(int m) async {
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _days == 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Pune un titlu și alege cel puțin o zi.', 'Add a title and pick at least one day.'))));
      return;
    }
    final r = widget.rule ?? Rule(title: '');
    r
      ..title = _title.text.trim()
      ..category = _cat
      ..days = _days
      ..parity = _parity
      ..startMin = _start
      ..endMin = _end
      ..priority = _prio
      ..reminderMinutes = _rem
      ..from = _from
      ..until = _until
      ..skip = _skip;
    await Db.saveRule(r);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Ștergi regula?', 'Delete the rule?')),
        content: Text(tr('Dispar toate aparițiile ei din calendar.', 'All its occurrences disappear from the calendar.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Nu', 'No'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Șterge', 'Delete'))),
        ],
      ),
    );
    if (ok == true) {
      await Db.deleteRule(widget.rule!);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final df = DateFormat('d MMM yyyy', L.loc);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? tr('Regulă nouă', 'New rule') : tr('Editează regula', 'Edit rule')),
        actions: [
          if (widget.rule != null)
            IconButton(icon: const Icon(Icons.delete_outline), onPressed: _delete),
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                labelText: tr('Titlu (ex. Job, Facultate)', 'Title (e.g. Work, School)'),
                border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Text(tr('Zile', 'Days'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          Wrap(spacing: 6, children: [
            for (var i = 0; i < 7; i++)
              FilterChip(
                label: Text(weekdayShort[i]),
                selected: _days & (1 << i) != 0,
                onSelected: (v) =>
                    setState(() => _days = v ? _days | (1 << i) : _days & ~(1 << i)),
              ),
          ]),
          Wrap(spacing: 6, children: [
            ActionChip(label: Text(tr('L–V', 'Mon–Fri')), onPressed: () => setState(() => _days = 0x1F)),
            ActionChip(label: Text(tr('S–D', 'Sat–Sun')), onPressed: () => setState(() => _days = 0x60)),
            ActionChip(label: Text(tr('Zilnic', 'Daily')), onPressed: () => setState(() => _days = 0x7F)),
          ]),
          const SizedBox(height: 16),
          Text(tr('Săptămâni', 'Weeks'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(tr('Toate', 'All'))),
              ButtonSegment(value: 1, label: Text(tr('Pare', 'Even'))),
              ButtonSegment(value: 2, label: Text(tr('Impare', 'Odd'))),
            ],
            selected: {_parity},
            onSelectionChanged: (s) => setState(() => _parity = s.first),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.schedule),
                label: Text('${tr('De la', 'From')} ${Rule.fmtMin(_start)}'),
                onPressed: () async {
                  final m = await _pickTime(_start);
                  if (m != null) setState(() => _start = m);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.schedule_outlined),
                label: Text('${tr('Până la', 'To')} ${Rule.fmtMin(_end)}'),
                onPressed: () async {
                  final m = await _pickTime(_end);
                  if (m != null) setState(() => _end = m);
                },
              ),
            ),
          ]),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _cat,
            decoration: InputDecoration(
                labelText: tr('Categorie', 'Category'), border: const OutlineInputBorder()),
            items: categories.entries
                .map((c) => DropdownMenuItem(value: c.key, child: Text(c.value)))
                .toList(),
            onChanged: (v) => setState(() => _cat = v ?? 'job'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Prioritar (notificare)', 'Priority (notification)')),
            value: _prio,
            onChanged: (v) => setState(() => _prio = v),
          ),
          if (_prio)
            DropdownButtonFormField<int>(
              value: _rem,
              decoration: InputDecoration(
                  labelText: tr('Reminder', 'Reminder'), border: const OutlineInputBorder()),
              items: reminderOptions.entries
                  .map((r) => DropdownMenuItem(value: r.key, child: Text(r.value)))
                  .toList(),
              onChanged: (v) => setState(() => _rem = v ?? 30),
            ),
          const SizedBox(height: 16),
          Text(tr('Perioadă (opțional)', 'Period (optional)'), style: Theme.of(context).textTheme.titleSmall),
          Row(children: [
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                      context: context,
                      initialDate: _from ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035));
                  setState(() => _from = d);
                },
                child: Text(_from == null ? tr('De la: oricând', 'From: any time') : '${tr('De la', 'From')} ${df.format(_from!)}'),
              ),
            ),
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final d = await showDatePicker(
                      context: context,
                      initialDate: _until ?? DateTime.now(),
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2035));
                  setState(() => _until = d);
                },
                child: Text(_until == null ? tr('Până: oricând', 'Until: any time') : '${tr('Până', 'Until')} ${df.format(_until!)}'),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Text(tr('Zile sărite', 'Skipped days'), style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              icon: const Icon(Icons.event_busy),
              label: Text(tr('Adaugă perioadă', 'Add period')),
              onPressed: () async {
                final range = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2035));
                if (range == null) return;
                setState(() {
                  for (var d = range.start;
                      !d.isAfter(range.end);
                      d = DateTime(d.year, d.month, d.day + 1)) {
                    final k = Agenda.dayKey(d);
                    if (!_skip.contains(k)) _skip.add(k);
                  }
                  _skip.sort();
                });
              },
            ),
          ]),
          Text(tr('Ex. concediu, deplasare, zile libere.', 'E.g. holiday, trip, days off.'),
              style: TextStyle(fontSize: 12, color: cs.outline)),
          Wrap(spacing: 6, children: [
            for (final k in _skip)
              InputChip(
                label: Text(DateFormat('d MMM', L.loc).format(DateTime.parse(k))),
                onDeleted: () => setState(() => _skip.remove(k)),
              ),
          ]),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: Text(tr('Salvează', 'Save'))),
        ],
      ),
    );
  }
}
