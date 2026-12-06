import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../agenda.dart';
import '../db.dart';
import '../models.dart';
import '../photos.dart';

class EventEditPage extends StatefulWidget {
  final Event? event;
  final DateTime day;
  const EventEditPage({super.key, this.event, required this.day});

  @override
  State<EventEditPage> createState() => _EventEditPageState();
}

class _EventEditPageState extends State<EventEditPage> {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late DateTime _date;
  late TimeOfDay _start;
  TimeOfDay? _end;
  late String _cat;
  late bool _prio;
  late int _rem;
  late List<String> _imgs;

  @override
  void initState() {
    super.initState();
    final e = widget.event;
    _title = TextEditingController(text: e?.title ?? '');
    _notes = TextEditingController(text: e?.notes ?? '');
    _date = DateUtils.dateOnly(e?.start ?? widget.day);
    // Din vederea pe ore, `day` vine cu ora pe care ai atins-o.
    _start = e != null
        ? TimeOfDay.fromDateTime(e.start)
        : (widget.day.hour != 0
            ? TimeOfDay(hour: widget.day.hour, minute: 0)
            : const TimeOfDay(hour: 9, minute: 0));
    if (e == null && widget.day.hour != 0) {
      _end = TimeOfDay(hour: (widget.day.hour + 1) % 24, minute: 0);
    }
    _end = e?.end == null ? null : TimeOfDay.fromDateTime(e!.end!);
    _cat = e?.category ?? 'altele';
    _prio = e?.priority ?? false;
    _rem = e?.reminderMinutes ?? 30;
    if (!reminderOptions.containsKey(_rem)) _rem = 30;
    _imgs = List.of(e?.images ?? <String>[]);
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  String _t(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Pune un titlu.')));
      return;
    }
    final start =
        DateTime(_date.year, _date.month, _date.day, _start.hour, _start.minute);
    DateTime? end;
    if (_end != null) {
      end = DateTime(_date.year, _date.month, _date.day, _end!.hour, _end!.minute);
      if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
    }
    final ev = Event(
      id: widget.event?.id,
      title: _title.text.trim(),
      start: start,
      end: end,
      priority: _prio,
      reminderMinutes: _rem,
      notes: _notes.text.trim(),
      category: _cat,
      images: _imgs,
      source: widget.event?.source ?? 'manual',
      extId: widget.event?.extId,
    );
    // Avertisment dacă se suprapune cu altceva (inclusiv programul recurent).
    final clash = await Agenda.conflicts(ev);
    if (clash.isNotEmpty && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange),
          title: const Text('Se suprapune'),
          content: Text('În același interval ai deja:\n\n'
              '${clash.map((o) => '• ${o.title} (${o.timeLabel})').join('\n')}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Modific ora')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Salvează oricum')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await Db.save(ev);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ștergi evenimentul?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Nu')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Șterge')),
        ],
      ),
    );
    if (ok == true) {
      await Db.delete(widget.event!);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.event == null ? 'Eveniment nou' : 'Editează'),
        actions: [
          if (widget.event != null)
            IconButton(
                icon: const Icon(Icons.delete_outline), onPressed: _delete),
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                labelText: 'Titlu', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: Text(DateFormat('EEEE, d MMMM yyyy', 'ro').format(_date)),
            onPressed: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(2020),
                lastDate: DateTime(2035, 12, 31),
              );
              if (d != null) setState(() => _date = d);
            },
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.schedule),
                label: Text('Start ${_t(_start)}'),
                onPressed: () async {
                  final t = await showTimePicker(
                      context: context, initialTime: _start);
                  if (t != null) setState(() => _start = t);
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.schedule_outlined),
                label: Text(_end == null ? 'Sfârșit' : 'Până ${_t(_end!)}'),
                onPressed: () async {
                  final t = await showTimePicker(
                      context: context,
                      initialTime: _end ??
                          TimeOfDay(
                              hour: (_start.hour + 1) % 24,
                              minute: _start.minute));
                  if (t != null) setState(() => _end = t);
                },
                onLongPress: () => setState(() => _end = null),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _cat,
            decoration: const InputDecoration(
                labelText: 'Categorie', border: OutlineInputBorder()),
            items: categories.entries
                .map((c) => DropdownMenuItem(
                      value: c.key,
                      child: Row(children: [
                        CircleAvatar(radius: 6, backgroundColor: catColor(c.key)),
                        const SizedBox(width: 8),
                        Text(c.value),
                      ]),
                    ))
                .toList(),
            onChanged: (v) => setState(() => _cat = v ?? 'altele'),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(Icons.star,
                color: _prio ? Colors.red : Theme.of(context).disabledColor),
            title: const Text('Prioritar'),
            subtitle: const Text('Primești notificare'),
            value: _prio,
            onChanged: (v) => setState(() => _prio = v),
          ),
          if (_prio)
            DropdownButtonFormField<int>(
              value: _rem,
              decoration: const InputDecoration(
                  labelText: 'Reminder', border: OutlineInputBorder()),
              items: reminderOptions.entries
                  .map((r) =>
                      DropdownMenuItem(value: r.key, child: Text(r.value)))
                  .toList(),
              onChanged: (v) => setState(() => _rem = v ?? 30),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                labelText: 'Notițe', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Text('Poze', style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('Adaugă'),
              onPressed: () async {
                final list = await Photos.pick(context);
                if (list.isNotEmpty) setState(() => _imgs.addAll(list));
              },
            ),
          ]),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final img in _imgs)
                PhotoThumb(img,
                    size: 96, onRemove: () => setState(() => _imgs.remove(img))),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('Salvează')),
        ],
      ),
    );
  }
}
