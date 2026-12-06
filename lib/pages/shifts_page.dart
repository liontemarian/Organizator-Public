import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_calendar/table_calendar.dart';

import '../agenda.dart';
import '../db.dart';
import '../l10n.dart';
import '../models.dart';
import '../ocr/schedule_parser.dart';
import 'import_page.dart';

/// Șablon de tură (ex. „Tură zi 09:40–17:00”).
class ShiftTemplate {
  String name;
  int start;
  int end;
  ShiftTemplate(this.name, this.start, this.end);

  String get label => '$name · ${Rule.fmtMin(start)}–${Rule.fmtMin(end)}';
  Map<String, Object> toJson() => {'n': name, 's': start, 'e': end};
  factory ShiftTemplate.fromJson(Map<String, dynamic> m) =>
      ShiftTemplate('${m['n']}', (m['s'] as num).toInt(), (m['e'] as num).toInt());

  static List<ShiftTemplate> defaults() => [
        ShiftTemplate(tr('Tură zi', 'Day shift'), 9 * 60, 17 * 60),
        ShiftTemplate(tr('Tură lungă', 'Long shift'), 10 * 60, 22 * 60),
        ShiftTemplate(tr('Tură noapte', 'Night shift'), 22 * 60, 6 * 60),
      ];

  static Future<List<ShiftTemplate>> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('shift_templates');
    if (raw == null) return defaults();
    try {
      return [
        for (final x in jsonDecode(raw) as List)
          if (x is Map) ShiftTemplate.fromJson(Map<String, dynamic>.from(x))
      ];
    } catch (_) {
      return defaults();
    }
  }

  static Future<void> saveAll(List<ShiftTemplate> l) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('shift_templates', jsonEncode([for (final t in l) t.toJson()]));
  }
}

/// Programul de ture: atingi o zi și alegi tura din șabloane.
class ShiftsPage extends StatefulWidget {
  const ShiftsPage({super.key});
  @override
  State<ShiftsPage> createState() => _ShiftsPageState();
}

class _ShiftsPageState extends State<ShiftsPage> {
  DateTime _focused = DateTime.now();
  DateTime _selected = DateUtils.dateOnly(DateTime.now());
  List<ShiftTemplate> _templates = [];
  Map<DateTime, List<Event>> _shifts = {};
  Map<DateTime, int> _clashes = {};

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
    final t = await ShiftTemplate.load();
    final from = DateTime(_focused.year, _focused.month - 1, 1);
    final to = DateTime(_focused.year, _focused.month + 2, 1);
    final all = await Agenda.range(from, to);
    final m = <DateTime, List<Event>>{};
    for (final e in all.where((e) => e.source == 'tura')) {
      m.putIfAbsent(DateUtils.dateOnly(e.start), () => []).add(e);
    }
    final c = <DateTime, int>{};
    for (final (a, _) in Agenda.allConflicts(all)) {
      final d = DateUtils.dateOnly(a.start);
      c[d] = (c[d] ?? 0) + 1;
    }
    if (!mounted) return;
    setState(() {
      _templates = t;
      _shifts = m;
      _clashes = c;
    });
  }

  List<Event> _day(DateTime d) => _shifts[DateUtils.dateOnly(d)] ?? [];

  Future<void> _assign(DateTime day) async {
    final choice = await showModalBottomSheet<Object>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            title: Text(toBeginningOfSentenceCase(DateFormat('EEEE, d MMMM', L.loc).format(day)) ?? ''),
            subtitle: Text(tr('Alege tura', 'Pick the shift')),
          ),
          for (final t in _templates)
            ListTile(
              leading: const Icon(Icons.work_outline),
              title: Text(t.label),
              onTap: () => Navigator.pop(c, t),
            ),
          if (_day(day).isNotEmpty)
            ListTile(
              leading: const Icon(Icons.event_busy),
              title: Text(tr('Zi liberă (șterge turele din ziua asta)', 'Day off (remove shifts this day)')),
              onTap: () => Navigator.pop(c, 'off'),
            ),
        ]),
      ),
    );
    if (choice == null) return;
    if (choice == 'off') {
      for (final e in _day(day)) {
        await Db.delete(e);
      }
      return;
    }
    final t = choice as ShiftTemplate;
    final start = day.add(Duration(minutes: t.start));
    var end = day.add(Duration(minutes: t.end));
    if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
    final ev = Event(
        title: t.name, start: start, end: end, category: 'job', source: 'tura');
    final clash = await Agenda.conflicts(ev);
    await Db.save(ev);
    if (!mounted || clash.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('⚠️ Se suprapune cu: ${Agenda.conflictText(clash)}',
          '⚠️ Overlaps with: ${Agenda.conflictText(clash)}')),
    ));
  }

  Future<void> _editTemplates() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ShiftTemplatesPage()));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final day = _day(_selected);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Ture', 'Shifts')), actions: [
        IconButton(
          tooltip: tr('Import ture din poză', 'Import shifts from photo'),
          icon: const Icon(Icons.document_scanner_outlined),
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const ImportPage(mode: ParseMode.shifts))),
        ),
        IconButton(
          tooltip: tr('Șabloane de tură', 'Shift templates'),
          icon: const Icon(Icons.tune),
          onPressed: _editTemplates,
        ),
      ]),
      body: ListView(children: [
        TableCalendar<Event>(
          locale: L.loc,
          firstDay: DateTime(2020),
          lastDay: DateTime(2035, 12, 31),
          focusedDay: _focused,
          startingDayOfWeek: StartingDayOfWeek.monday,
          availableCalendarFormats: {CalendarFormat.month: tr('Lună', 'Month')},
          headerStyle: const HeaderStyle(titleCentered: true, formatButtonVisible: false),
          selectedDayPredicate: (d) => isSameDay(d, _selected),
          eventLoader: _day,
          onDaySelected: (s, f) {
            setState(() {
              _selected = DateUtils.dateOnly(s);
              _focused = f;
            });
            _assign(DateUtils.dateOnly(s));
          },
          onPageChanged: (f) {
            _focused = f;
            _load();
          },
          calendarBuilders: CalendarBuilders(
            markerBuilder: (ctx, d, evs) {
              final clash = _clashes[DateUtils.dateOnly(d)] ?? 0;
              if (evs.isEmpty && clash == 0) return null;
              return Positioned(
                bottom: 2,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (evs.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                          color: catColor('job'), borderRadius: BorderRadius.circular(4)),
                      child: Text(DateFormat('HH').format(evs.first.start),
                          style: const TextStyle(fontSize: 9, color: Colors.white)),
                    ),
                  if (clash > 0) const Icon(Icons.warning_amber_rounded, size: 11, color: Colors.orange),
                ]),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            tr('Atinge o zi ca să pui o tură din șabloane. Ziua cu ⚠️ are suprapuneri cu alte activități.',
                'Tap a day to add a shift from your templates. Days with ⚠️ have overlaps.'),
            style: TextStyle(fontSize: 12, color: cs.outline),
          ),
        ),
        for (final e in day)
          ListTile(
            leading: Icon(Icons.work_outline, color: catColor('job')),
            title: Text(e.title),
            subtitle: Text(e.timeLabel),
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () => Db.delete(e),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
          title: Text(tr('Toate suprapunerile (30 de zile)', 'All overlaps (30 days)')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => const ConflictsPage())),
        ),
      ]),
    );
  }
}

class ShiftTemplatesPage extends StatefulWidget {
  const ShiftTemplatesPage({super.key});
  @override
  State<ShiftTemplatesPage> createState() => _ShiftTemplatesPageState();
}

class _ShiftTemplatesPageState extends State<ShiftTemplatesPage> {
  List<ShiftTemplate> _t = [];

  @override
  void initState() {
    super.initState();
    ShiftTemplate.load().then((v) => setState(() => _t = v));
  }

  Future<void> _edit(ShiftTemplate? t) async {
    final name = TextEditingController(text: t?.name ?? '');
    var s = t?.start ?? 9 * 60;
    var e = t?.end ?? 17 * 60;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(t == null ? tr('Șablon nou', 'New template') : tr('Editează', 'Edit')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration: InputDecoration(labelText: tr('Nume (ex. Tură zi)', 'Name (e.g. Day shift)'))),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final x = await showTimePicker(
                        context: c, initialTime: TimeOfDay(hour: s ~/ 60, minute: s % 60));
                    if (x != null) set(() => s = x.hour * 60 + x.minute);
                  },
                  child: Text(Rule.fmtMin(s)),
                ),
              ),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–')),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    final x = await showTimePicker(
                        context: c, initialTime: TimeOfDay(hour: e ~/ 60, minute: e % 60));
                    if (x != null) set(() => e = x.hour * 60 + x.minute);
                  },
                  child: Text(Rule.fmtMin(e)),
                ),
              ),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Renunță', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Salvează', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    setState(() {
      if (t == null) {
        _t.add(ShiftTemplate(name.text.trim(), s, e));
      } else {
        t
          ..name = name.text.trim()
          ..start = s
          ..end = e;
      }
    });
    await ShiftTemplate.saveAll(_t);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Șabloane de tură', 'Shift templates'))),
        floatingActionButton: FloatingActionButton(
          onPressed: () => _edit(null),
          child: const Icon(Icons.add),
        ),
        body: ListView(children: [
          for (final t in _t)
            ListTile(
              leading: const Icon(Icons.work_outline),
              title: Text(t.name),
              subtitle: Text('${Rule.fmtMin(t.start)}–${Rule.fmtMin(t.end)}'),
              onTap: () => _edit(t),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  setState(() => _t.remove(t));
                  await ShiftTemplate.saveAll(_t);
                },
              ),
            ),
        ]),
      );
}

/// Lista suprapunerilor din următoarele 30 de zile (ture, cursuri, examene…).
class ConflictsPage extends StatefulWidget {
  const ConflictsPage({super.key});
  @override
  State<ConflictsPage> createState() => _ConflictsPageState();
}

class _ConflictsPageState extends State<ConflictsPage> {
  List<(Event, Event)>? _c;

  @override
  void initState() {
    super.initState();
    final today = DateUtils.dateOnly(DateTime.now());
    Agenda.range(today, today.add(const Duration(days: 30)))
        .then((all) => setState(() => _c = Agenda.allConflicts(all)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _c;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Suprapuneri', 'Overlaps'))),
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : c.isEmpty
              ? Center(
                  child: Text(tr('Nicio suprapunere în următoarele 30 de zile. 🎉',
                      'No overlaps in the next 30 days. 🎉'),
                      style: TextStyle(color: cs.outline)))
              : ListView(children: [
                  for (final (a, b) in c)
                    ListTile(
                      leading: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
                      title: Text('${a.title}  ×  ${b.title}'),
                      subtitle: Text('${dayLabel(a.start)} · ${a.timeLabel} / ${b.timeLabel}'),
                    ),
                ]),
    );
  }
}
