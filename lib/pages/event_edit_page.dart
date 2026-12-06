import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../agenda.dart';
import '../db.dart';
import '../l10n.dart';
import '../models.dart';
import '../photos.dart';
import 'notes_page.dart';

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
          .showSnackBar(SnackBar(content: Text(tr('Pune un titlu.', 'Add a title.'))));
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
          title: Text(tr('Se suprapune', 'Overlap')),
          content: Text('${tr('În același interval ai deja:', 'In the same interval you already have:')}\n\n'
              '${clash.map((o) => '• ${o.title} (${o.timeLabel})').join('\n')}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(tr('Modific ora', 'Change time'))),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(tr('Salvează oricum', 'Save anyway'))),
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
        title: Text(tr('Ștergi evenimentul?', 'Delete the event?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Nu', 'No'))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Șterge', 'Delete'))),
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
        title: Text(widget.event == null ? tr('Eveniment nou', 'New event') : tr('Editează', 'Edit')),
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
            decoration: InputDecoration(
                labelText: tr('Titlu', 'Title'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.event),
            label: Text(DateFormat('EEEE, d MMMM yyyy', L.loc).format(_date)),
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
                label: Text('${tr('Start', 'Start')} ${_t(_start)}'),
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
                label: Text(_end == null ? tr('Sfârșit', 'End') : '${tr('Până', 'Until')} ${_t(_end!)}'),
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
            decoration: InputDecoration(
                labelText: tr('Categorie', 'Category'), border: const OutlineInputBorder()),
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
            title: Text(tr('Prioritar', 'Priority')),
            subtitle: Text(tr('Primești notificare', 'You get a notification')),
            value: _prio,
            onChanged: (v) => setState(() => _prio = v),
          ),
          if (_prio)
            DropdownButtonFormField<int>(
              value: _rem,
              decoration: InputDecoration(
                  labelText: tr('Reminder', 'Reminder'), border: const OutlineInputBorder()),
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
            decoration: InputDecoration(
                labelText: tr('Detalii', 'Details'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Text(tr('Poze', 'Photos'), style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(tr('Adaugă', 'Add')),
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
          if (widget.event?.id != null) ...[
            const SizedBox(height: 16),
            _LinkedNotes(eventId: widget.event!.id!),
          ],
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: Text(tr('Salvează', 'Save'))),
        ],
      ),
    );
  }
}

/// Notițele legate de un eveniment (ex. „de citit capitolul 3” la un curs).
class _LinkedNotes extends StatefulWidget {
  final int eventId;
  const _LinkedNotes({required this.eventId});
  @override
  State<_LinkedNotes> createState() => _LinkedNotesState();
}

class _LinkedNotesState extends State<_LinkedNotes> {
  List<Note> _notes = [];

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
    final n = await Db.notesForEvent(widget.eventId);
    if (mounted) setState(() => _notes = n);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(tr('Notițe legate', 'Linked notes'), style: Theme.of(context).textTheme.titleSmall),
        const Spacer(),
        TextButton.icon(
          icon: const Icon(Icons.note_add_outlined),
          label: Text(tr('Notiță nouă', 'New note')),
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => NoteEditPage(eventId: widget.eventId))),
        ),
      ]),
      for (final n in _notes)
        Card(
          child: ListTile(
            leading: Icon(n.items.isNotEmpty ? Icons.checklist : Icons.sticky_note_2_outlined),
            title: Text(n.title),
            subtitle: n.items.isNotEmpty
                ? Text('${n.items.where((i) => i.done).length}/${n.items.length}')
                : (n.body.isEmpty ? null : Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis)),
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => NoteEditPage(note: n))),
          ),
        ),
    ]);
  }
}
