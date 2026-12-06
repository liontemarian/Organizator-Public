import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../models.dart';

/// Ziua pe ore: fiecare eveniment e un bloc poziționat după oră; evenimentele
/// care se suprapun stau unul lângă altul. Linie roșie pentru ora curentă.
class DayTimeline extends StatefulWidget {
  final DateTime day;
  final List<Event> events;
  final void Function(Event) onTap;
  final void Function(DateTime) onEmptyTap;

  const DayTimeline({
    super.key,
    required this.day,
    required this.events,
    required this.onTap,
    required this.onEmptyTap,
  });

  @override
  State<DayTimeline> createState() => _DayTimelineState();
}

class _DayTimelineState extends State<DayTimeline> {
  static const hourH = 64.0;
  static const leftW = 48.0;
  final _scroll = ScrollController();
  Timer? _tick;

  bool get _isToday => DateUtils.isSameDay(widget.day, DateTime.now());

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && _isToday) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _jump());
  }

  @override
  void didUpdateWidget(DayTimeline old) {
    super.didUpdateWidget(old);
    if (!DateUtils.isSameDay(old.day, widget.day)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jump());
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Deschide la ora curentă (azi) sau la primul eveniment, altfel la 8:00.
  void _jump() {
    if (!_scroll.hasClients) return;
    double h;
    if (_isToday) {
      final n = DateTime.now();
      h = n.hour + n.minute / 60 - 1;
    } else if (widget.events.isNotEmpty) {
      final f = widget.events.first.start;
      h = f.hour + f.minute / 60 - 0.5;
    } else {
      h = 8;
    }
    final target = (h.clamp(0, 24) * hourH)
        .clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.jumpTo(target.toDouble());
  }

  double _y(DateTime t) {
    final start = DateUtils.dateOnly(widget.day);
    final mins = t.difference(start).inMinutes.clamp(0, 24 * 60);
    return mins / 60 * hourH;
  }

  /// Împarte evenimentele suprapuse pe coloane (ca în Google Calendar).
  List<(Event, int, int)> _layout() {
    final evs = [...widget.events]..sort((a, b) => a.start.compareTo(b.start));
    final out = <(Event, int, int)>[];
    var cluster = <Event>[];
    var colEnds = <DateTime>[];
    final colOf = <Event, int>{};
    DateTime? clusterEnd;

    void flush() {
      final n = colEnds.length;
      for (final e in cluster) {
        out.add((e, colOf[e]!, n));
      }
      cluster = [];
      colEnds = [];
      clusterEnd = null;
    }

    for (final e in evs) {
      if (clusterEnd != null && !e.start.isBefore(clusterEnd!)) flush();
      var col = colEnds.indexWhere((end) => !e.start.isBefore(end));
      if (col == -1) {
        col = colEnds.length;
        colEnds.add(e.effectiveEnd);
      } else {
        colEnds[col] = e.effectiveEnd;
      }
      colOf[e] = col;
      cluster.add(e);
      clusterEnd = clusterEnd == null || e.effectiveEnd.isAfter(clusterEnd!)
          ? e.effectiveEnd
          : clusterEnd;
    }
    flush();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placed = _layout();
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 88),
      child: SizedBox(
        height: 24 * hourH,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth - leftW - 8;
          return Stack(children: [
            // Grila de ore (atingere pe un loc liber = eveniment nou la ora aia)
            for (var h = 0; h < 24; h++)
              Positioned(
                top: h * hourH,
                left: 0,
                right: 0,
                height: hourH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onEmptyTap(
                      DateUtils.dateOnly(widget.day).add(Duration(hours: h))),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: leftW,
                      child: Transform.translate(
                        offset: const Offset(0, -7),
                        child: Text(
                          h == 0 ? '' : '${h.toString().padLeft(2, '0')}:00',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: cs.outline),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border(
                              top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5))),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            // Evenimentele
            for (final (e, col, cols) in placed)
              Positioned(
                top: _y(e.start) + 1,
                left: leftW + col * (w / cols) + 2,
                width: w / cols - 3,
                height: math.max(_y(e.effectiveEnd) - _y(e.start) - 2, 22),
                child: _block(e, cs),
              ),
            // Ora curentă
            if (_isToday)
              Positioned(
                top: _y(DateTime.now()) - 1,
                left: leftW - 6,
                right: 0,
                child: Row(children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                          color: Colors.red, shape: BoxShape.circle)),
                  Expanded(child: Container(height: 2, color: Colors.red)),
                ]),
              ),
          ]);
        }),
      ),
    );
  }

  Widget _block(Event e, ColorScheme cs) {
    final c = e.priority ? Colors.red : catColor(e.category);
    final past = e.effectiveEnd.isBefore(DateTime.now());
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Color.alphaBlend(
          c.withValues(alpha: dark ? 0.35 : 0.18), cs.surface),
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onTap(e),
        child: Opacity(
          opacity: past ? 0.55 : 1,
          child: Container(
            decoration: BoxDecoration(border: Border(left: BorderSide(color: c, width: 4))),
            padding: const EdgeInsets.fromLTRB(6, 3, 4, 2),
            child: LayoutBuilder(builder: (context, b) {
              final tall = b.maxHeight > 38;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${e.priority ? '⭐ ' : ''}${e.recurring ? '⟳ ' : ''}${e.title}',
                    maxLines: tall ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  if (tall)
                    Text(e.timeLabel,
                        maxLines: 1,
                        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// Banner pentru azi: ce e acum și ce urmează.
class NowNextBanner extends StatefulWidget {
  final List<Event> today;
  final void Function(Event) onTap;
  const NowNextBanner({super.key, required this.today, required this.onTap});

  @override
  State<NowNextBanner> createState() => _NowNextBannerState();
}

class _NowNextBannerState extends State<NowNextBanner> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  String _in(Duration d) {
    if (d.inMinutes < 1) return tr('acum', 'now');
    if (d.inMinutes < 60) return tr('în ${d.inMinutes} min', 'in ${d.inMinutes} min');
    final h = d.inHours;
    final m = d.inMinutes % 60;
    return m == 0 ? tr('în $h h', 'in $h h') : tr('în $h h $m min', 'in $h h $m min');
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final current = widget.today
        .where((e) => !e.start.isAfter(now) && e.effectiveEnd.isAfter(now))
        .toList();
    final next = widget.today.where((e) => e.start.isAfter(now)).toList();
    if (current.isEmpty && next.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    Widget row(String label, Event e, String trailing) => InkWell(
          onTap: () => widget.onTap(e),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                    color: e.priority ? Colors.red : catColor(e.category),
                    shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text('$label ', style: TextStyle(color: cs.onPrimaryContainer.withValues(alpha: 0.7))),
              Expanded(
                child: Text(e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: cs.onPrimaryContainer)),
              ),
              Text(trailing, style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer)),
            ]),
          ),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(children: [
        for (final e in current.take(2))
          row(tr('Acum:', 'Now:'), e, tr('până la ${hm(e.effectiveEnd)}', 'until ${hm(e.effectiveEnd)}')),
        if (next.isNotEmpty)
          row(tr('Urmează:', 'Next:'), next.first, '${hm(next.first.start)} · ${_in(next.first.start.difference(now))}'),
      ]),
    );
  }
}
