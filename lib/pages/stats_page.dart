import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../agenda.dart';
import '../app_settings.dart';
import '../db.dart';
import '../l10n.dart';
import '../models.dart';
import '../stats.dart';

/// Profil: statistici despre cum îți folosești timpul.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  /// 0 = săptămână, 1 = lună.
  int _period = 0;

  /// 0 = perioada curentă, -1 = cea dinainte etc.
  int _offset = 0;
  StatsResult? _now;
  StatsResult? _prev;
  (int, int) _awake = (420, 1380);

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

  (DateTime, DateTime) _range(int offset) {
    final today = DateUtils.dateOnly(DateTime.now());
    if (_period == 0) {
      final mon = Parity.mondayOf(today);
      final s = DateTime(mon.year, mon.month, mon.day + 7 * offset);
      return (s, DateTime(s.year, s.month, s.day + 7));
    }
    final s = DateTime(today.year, today.month + offset, 1);
    return (s, DateTime(s.year, s.month + 1, 1));
  }

  Future<void> _load() async {
    _awake = await AppSettings.awake();
    final (a, b) = _range(_offset);
    final (pa, pb) = _range(_offset - 1);
    final evs = await Agenda.range(pa.subtract(const Duration(days: 1)), b);
    if (!mounted) return;
    setState(() {
      _now = Stats.compute(evs, a, b, awakeFrom: _awake.$1, awakeTo: _awake.$2);
      _prev = Stats.compute(evs, pa, pb, awakeFrom: _awake.$1, awakeTo: _awake.$2);
    });
  }

  String _title() {
    final (a, b) = _range(_offset);
    if (_period == 1) {
      return toBeginningOfSentenceCase(DateFormat('MMMM yyyy', L.loc).format(a)) ?? '';
    }
    final last = b.subtract(const Duration(days: 1));
    return '${DateFormat('d MMM', L.loc).format(a)} – ${DateFormat('d MMM', L.loc).format(last)}';
  }

  String _dayName(int wd) =>
      toBeginningOfSentenceCase(DateFormat('EEEE', L.loc).format(DateTime(2024, 1, wd))) ?? '';

  Future<void> _editAwake() async {
    final from = await showTimePicker(
      context: context,
      helpText: tr('De obicei te trezești la', 'You usually wake up at'),
      initialTime: TimeOfDay(hour: _awake.$1 ~/ 60, minute: _awake.$1 % 60),
    );
    if (from == null || !mounted) return;
    final to = await showTimePicker(
      context: context,
      helpText: tr('De obicei te culci la', 'You usually go to bed at'),
      initialTime: TimeOfDay(hour: _awake.$2 ~/ 60, minute: _awake.$2 % 60),
    );
    if (to == null) return;
    await AppSettings.setAwake(from.hour * 60 + from.minute, to.hour * 60 + to.minute);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = _now;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Profil și statistici', 'Profile & stats')),
        actions: [
          IconButton(
            tooltip: tr('Orele în care ești treaz', 'Your waking hours'),
            icon: const Icon(Icons.bedtime_outlined),
            onPressed: _editAwake,
          ),
        ],
      ),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 0, label: Text(tr('Săptămână', 'Week'))),
                    ButtonSegment(value: 1, label: Text(tr('Lună', 'Month'))),
                  ],
                  selected: {_period},
                  onSelectionChanged: (s) {
                    setState(() {
                      _period = s.first;
                      _offset = 0;
                    });
                    _load();
                  },
                ),
                Row(children: [
                  IconButton(
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () {
                        _offset--;
                        _load();
                      }),
                  Expanded(
                    child: Text(_title(),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  IconButton(
                      icon: const Icon(Icons.chevron_right),
                      onPressed: () {
                        _offset++;
                        _load();
                      }),
                ]),
                Text(
                  tr('Timpul liber se calculează între ${Rule.fmtMin(_awake.$1)} și ${Rule.fmtMin(_awake.$2)} (orele în care ești treaz).',
                      'Free time is counted between ${Rule.fmtMin(_awake.$1)} and ${Rule.fmtMin(_awake.$2)} (your waking hours).'),
                  style: TextStyle(fontSize: 12, color: cs.outline),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.45,
                  children: [
                    _tile(cs, Icons.self_improvement, tr('Timp liber', 'Free time'), r.free,
                        r.perDay(r.free), _prev?.free, Colors.green),
                    _tile(cs, Icons.event_busy, tr('Ocupat', 'Busy'), r.busy, r.perDay(r.busy),
                        _prev?.busy, cs.primary),
                    _tile(cs, Icons.work_outline, tr('Muncă', 'Work'), r.cat('job'),
                        r.perDay(r.cat('job')), _prev?.cat('job'), catColor('job')),
                    _tile(cs, Icons.school_outlined, tr('Facultate', 'School'), r.cat('master'),
                        r.perDay(r.cat('master')), _prev?.cat('master'), catColor('master')),
                  ],
                ),
                const SizedBox(height: 16),
                _card(
                  tr('Pe categorii', 'By category'),
                  r.busy == 0
                      ? Text(tr('Nimic programat în perioada asta.', 'Nothing scheduled in this period.'),
                          style: TextStyle(color: cs.outline))
                      : Row(children: [
                          SizedBox(
                            width: 120,
                            height: 120,
                            child: CustomPaint(
                              painter: _Donut([
                                for (final c in categories.keys)
                                  if (r.cat(c) > 0) (r.cat(c).toDouble(), catColor(c))
                              ], cs.surfaceContainerHighest),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final c in categories.entries)
                                  if (r.cat(c.key) > 0)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Row(children: [
                                        CircleAvatar(radius: 5, backgroundColor: catColor(c.key)),
                                        const SizedBox(width: 6),
                                        Expanded(child: Text(c.value)),
                                        Text(
                                            '${(100 * r.cat(c.key) / math.max(1, r.byCategory.values.fold(0, (a, b) => a + b))).round()}%  ·  ${Stats.fmt(r.cat(c.key))}',
                                            style: TextStyle(fontSize: 12, color: cs.outline)),
                                      ]),
                                    ),
                              ],
                            ),
                          ),
                        ]),
                ),
                const SizedBox(height: 12),
                _card(
                  tr('Ocupat în medie, pe zile', 'Average busy time by day'),
                  Column(children: [
                    for (var wd = 1; wd <= 7; wd++)
                      if ((r.daysByWeekday[wd] ?? 0) > 0) _bar(cs, wd, r),
                  ]),
                ),
                const SizedBox(height: 12),
                _card(
                  tr('Pe scurt', 'In short'),
                  Column(children: [
                    if (r.busiestWeekday != null)
                      _fact(Icons.trending_up, tr('Cea mai încărcată zi', 'Busiest day'),
                          '${_dayName(r.busiestWeekday!)} · ${Stats.fmt(r.avgBusy(r.busiestWeekday!))}'),
                    if (r.freestWeekday != null)
                      _fact(Icons.beach_access_outlined, tr('Cea mai liberă zi', 'Freest day'),
                          '${_dayName(r.freestWeekday!)} · ${Stats.fmt(r.avgFree(r.freestWeekday!))} ${tr('libere', 'free')}'),
                    _fact(Icons.weekend_outlined, tr('Muncă în weekend', 'Weekend work'),
                        Stats.fmt(r.weekendWork)),
                    _fact(Icons.menu_book_outlined, tr('Învățat', 'Study'), Stats.fmt(r.cat('invatat'))),
                    _fact(Icons.directions_bus_outlined, tr('Pe drum', 'Commuting'), Stats.fmt(r.cat('drum'))),
                    _fact(Icons.warning_amber_rounded, tr('Suprapuneri', 'Overlaps'), '${r.conflicts}',
                        color: r.conflicts > 0 ? Colors.orange : null),
                  ]),
                ),
                const SizedBox(height: 24),
              ]),
            ),
    );
  }

  Widget _card(String title, Widget child) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 10),
            child,
          ]),
        ),
      );

  Widget _tile(ColorScheme cs, IconData icon, String label, int total, double perDay, int? prev,
      Color color) {
    final diff = prev == null ? 0 : total - prev;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          ]),
          const Spacer(),
          Text(Stats.fmt(total),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
          Text('${Stats.fmt(perDay)} ${tr('/ zi', '/ day')}',
              style: TextStyle(fontSize: 12, color: cs.outline)),
          if (prev != null && diff.abs() >= 30)
            Text(
              '${diff > 0 ? '▲' : '▼'} ${Stats.fmt(diff.abs())} ${tr('față de perioada trecută', 'vs previous')}',
              style: TextStyle(fontSize: 11, color: cs.outline),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ]),
      ),
    );
  }

  Widget _bar(ColorScheme cs, int wd, StatsResult r) {
    double maxAvg = 1;
    for (var d = 1; d <= 7; d++) {
      maxAvg = math.max(maxAvg, r.avgBusy(d));
    }
    final v = r.avgBusy(wd);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 40, child: Text(weekdayShort[wd - 1])),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: v / maxAvg,
              minHeight: 12,
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
        ),
        SizedBox(
            width: 76,
            child: Text(Stats.fmt(v),
                textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: cs.outline))),
      ]),
    );
  }

  Widget _fact(IconData icon, String label, String value, {Color? color}) => ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: color),
        title: Text(label),
        trailing: Text(value, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
      );
}

/// Grafic circular (inel) desenat direct, fără bibliotecă externă.
class _Donut extends CustomPainter {
  final List<(double, Color)> parts;
  final Color track;
  _Donut(this.parts, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.18;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    final total = parts.fold<double>(0, (a, b) => a + b.$1);
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (final (v, c) in parts) {
      final sweep = v / total * math.pi * 2;
      canvas.drawArc(rect, start, sweep, false, paint..color = c);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _Donut old) => true;
}
