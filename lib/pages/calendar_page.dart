import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_calendar/table_calendar.dart';

import '../agenda.dart';
import '../db.dart';
import '../email_sync.dart';
import '../models.dart';
import 'day_timeline.dart';
import 'event_edit_page.dart';
import 'rules_page.dart';

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  DateTime _focused = DateTime.now();
  DateTime _selected = DateUtils.dateOnly(DateTime.now());
  CalendarFormat _format = CalendarFormat.month;
  Map<DateTime, List<Event>> _byDay = {};

  /// true = vedere pe ore, false = listă.
  bool _hours = true;

  @override
  void initState() {
    super.initState();
    Db.changed.addListener(_load);
    _load();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _hours = p.getBool('cal_hours') ?? true;
        _format = CalendarFormat.values[(p.getInt('cal_format') ?? 0)
            .clamp(0, CalendarFormat.values.length - 1)];
      });
    });
  }

  Future<void> _setHours(bool v) async {
    setState(() => _hours = v);
    (await SharedPreferences.getInstance()).setBool('cal_hours', v);
  }

  /// Glisare stânga/dreapta pe zona de jos = ziua următoare / anterioară.
  void _shiftDay(int delta) {
    final d = DateTime(_selected.year, _selected.month, _selected.day + delta);
    final reload = d.month != _focused.month;
    setState(() {
      _selected = d;
      _focused = d;
    });
    if (reload) _load();
  }

  @override
  void dispose() {
    Db.changed.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final from = DateTime(_focused.year, _focused.month - 1, 1);
    final to = DateTime(_focused.year, _focused.month + 2, 1);
    final list = await Agenda.range(from, to);
    final m = <DateTime, List<Event>>{};
    for (final e in list) {
      m.putIfAbsent(DateUtils.dateOnly(e.start), () => []).add(e);
    }
    if (mounted) setState(() => _byDay = m);
  }

  List<Event> _events(DateTime d) => _byDay[DateUtils.dateOnly(d)] ?? [];

  bool _syncing = false;

  Future<void> _syncEmail() async {
    final cfg = await EmailConfig.load();
    if (!mounted) return;
    if (!cfg.complete) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Configurează emailul în Setări mai întâi.')));
      return;
    }
    setState(() => _syncing = true);
    final r = await EmailSync.run();
    if (!mounted) return;
    setState(() => _syncing = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(r.added.isEmpty
          ? r.summary
          : '${r.summary}\n${r.added.map((e) => '• ${dayLabel(e.start)} ${hm(e.start)} ${e.title}').join('\n')}'),
      duration: const Duration(seconds: 6),
    ));
  }

  void _open(Event? e, {DateTime? at}) {
    if (e != null && e.recurring) {
      _openRecurring(e);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EventEditPage(event: e, day: at ?? _selected)),
    );
  }

  /// Apariție din programul recurent: editezi regula sau sari doar ziua asta.
  Future<void> _openRecurring(Event e) async {
    final rules = await Db.rules();
    final matches = rules.where((r) => r.id == e.ruleId);
    final rule = matches.isEmpty ? null : matches.first;
    if (rule == null || !mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(
            title: Text(rule.title),
            subtitle: Text('${rule.daysLabel} · ${rule.timeLabel} · ${rule.parityLabel}'),
          ),
          ListTile(
            leading: const Icon(Icons.event_busy),
            title: Text('Sari doar ${DateFormat('EEEE, d MMM', 'ro').format(e.start)}'),
            subtitle: const Text('Ex. zi liberă, concediu, deplasare'),
            onTap: () => Navigator.pop(c, 'skip'),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Editează regula'),
            onTap: () => Navigator.pop(c, 'edit'),
          ),
        ]),
      ),
    );
    if (choice == 'skip') {
      rule.skip.add(Agenda.dayKey(e.start));
      await Db.saveRule(rule);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${rule.title} sărit pe ${DateFormat('d MMM', 'ro').format(e.start)}'),
        action: SnackBarAction(
          label: 'Anulează',
          onPressed: () {
            rule.skip.remove(Agenda.dayKey(e.start));
            Db.saveRule(rule);
          },
        ),
      ));
    } else if (choice == 'edit' && mounted) {
      Navigator.push(
          context, MaterialPageRoute(builder: (_) => RuleEditPage(rule: rule)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dayEvents = _events(_selected);
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Organizator'),
        actions: [
          _syncing
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(
                  tooltip: 'Verifică emailul',
                  icon: const Icon(Icons.mark_email_unread_outlined),
                  onPressed: _syncEmail,
                ),
          IconButton(
            tooltip: 'Program recurent',
            icon: const Icon(Icons.repeat),
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const RulesPage())),
          ),
          IconButton(
            tooltip: 'Azi',
            icon: const Icon(Icons.today),
            onPressed: () {
              setState(() {
                _focused = DateTime.now();
                _selected = DateUtils.dateOnly(_focused);
              });
              _load();
            },
          ),
        ],
      ),
      body: Column(children: [
        TableCalendar<Event>(
          locale: 'ro',
          firstDay: DateTime(2020),
          lastDay: DateTime(2035, 12, 31),
          focusedDay: _focused,
          startingDayOfWeek: StartingDayOfWeek.monday,
          calendarFormat: _format,
          availableCalendarFormats: const {
            CalendarFormat.month: 'Lună',
            CalendarFormat.twoWeeks: '2 săpt.',
            CalendarFormat.week: 'Săpt.',
          },
          headerStyle: const HeaderStyle(
              titleCentered: true, formatButtonShowsNext: false),
          selectedDayPredicate: (d) => isSameDay(d, _selected),
          eventLoader: _events,
          onFormatChanged: (f) {
            setState(() => _format = f);
            SharedPreferences.getInstance()
                .then((p) => p.setInt('cal_format', CalendarFormat.values.indexOf(f)));
          },
          onDaySelected: (s, f) => setState(() {
            _selected = DateUtils.dateOnly(s);
            _focused = f;
          }),
          onPageChanged: (f) {
            _focused = f;
            _load();
          },
          calendarBuilders: CalendarBuilders(
            markerBuilder: (ctx, day, evs) => evs.isEmpty
                ? null
                : Positioned(
                    bottom: 4,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: evs
                          .take(3)
                          .map<Widget>((e) => Container(
                                width: 6,
                                height: 6,
                                margin:
                                    const EdgeInsets.symmetric(horizontal: 1),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: e.priority
                                      ? Colors.red
                                      : catColor(e.category),
                                ),
                              ))
                          .followedBy([
                        if (evs.length > 3)
                          Text('+', style: TextStyle(fontSize: 9, color: cs.outline)),
                      ]).toList(),
                    ),
                  ),
          ),
        ),
        const Divider(height: 1),
        if (DateUtils.isSameDay(_selected, DateTime.now()))
          NowNextBanner(today: dayEvents, onTap: _open),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 0),
          child: Row(children: [
            Expanded(
              child: Text(
                toBeginningOfSentenceCase(
                        DateFormat('EEEE, d MMMM', 'ro').format(_selected)) ??
                    '',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            Text('${dayEvents.length}', style: TextStyle(color: cs.outline)),
            IconButton(
              tooltip: _hours ? 'Vedere listă' : 'Vedere pe ore',
              icon: Icon(_hours ? Icons.view_agenda_outlined : Icons.schedule),
              onPressed: () => _setHours(!_hours),
            ),
          ]),
        ),
        Expanded(
          child: GestureDetector(
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() < 300) return;
              _shiftDay(v < 0 ? 1 : -1);
            },
            child: _hours
                ? DayTimeline(
                    day: _selected,
                    events: dayEvents,
                    onTap: _open,
                    onEmptyTap: (t) => _open(null, at: t),
                  )
                : dayEvents.isEmpty
                    ? Center(
                        child: Text('Nimic programat.\nApasă + sau scrie-i asistentului.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: cs.outline)))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                        itemCount: dayEvents.length,
                        itemBuilder: (_, i) => _tile(dayEvents[i], dayEvents),
                      ),
          ),
        ),
      ]),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _open(null),
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _tile(Event e, List<Event> day) {
    final c = catColor(e.category);
    final clash = day.where((o) => !identical(o, e) && e.overlaps(o)).toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(e),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(width: 5, color: e.priority ? Colors.red : c),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Text(e.timeLabel,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                            color: c.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6)),
                        child: Text(categories[e.category] ?? e.category,
                            style: TextStyle(fontSize: 11, color: c)),
                      ),
                      const Spacer(),
                      if (clash.isNotEmpty) ...[
                        Tooltip(
                          message: 'Se suprapune cu: ${Agenda.conflictText(clash)}',
                          child: const Icon(Icons.warning_amber_rounded,
                              size: 18, color: Colors.orange),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (e.recurring) ...[
                        const Icon(Icons.repeat, size: 16),
                        const SizedBox(width: 6),
                      ],
                      if (e.fromEmail) ...[
                        const Icon(Icons.mail_outline, size: 16),
                        const SizedBox(width: 6),
                      ],
                      if (e.images.isNotEmpty) ...[
                        const Icon(Icons.photo_outlined, size: 16),
                        Text(' ${e.images.length}'),
                        const SizedBox(width: 6),
                      ],
                      if (e.priority)
                        const Icon(Icons.star, size: 18, color: Colors.red),
                    ]),
                    const SizedBox(height: 4),
                    Text(e.title, style: Theme.of(context).textTheme.titleSmall),
                    if (clash.isNotEmpty)
                      Text('⚠️ Se suprapune cu: ${Agenda.conflictText(clash)}',
                          style: const TextStyle(fontSize: 12, color: Colors.orange)),
                    if (e.notes.isNotEmpty)
                      Text(e.notes,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
