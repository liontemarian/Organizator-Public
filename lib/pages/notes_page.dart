import 'package:flutter/material.dart';

import '../db.dart';
import '../l10n.dart';
import '../models.dart';
import '../ocr/ocr.dart';
import '../photos.dart';

class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  List<Note> _notes = [];
  String? _cat;
  bool _showDone = false;
  bool _searching = false;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    Db.changed.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    Db.changed.removeListener(_load);
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final n = await Db.notes();
    if (mounted) setState(() => _notes = n);
  }

  void _open(Note? n) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => NoteEditPage(note: n)));

  Future<void> _toggle(Note n) async {
    n.done = !n.done;
    await Db.saveNote(n);
  }

  Future<void> _remove(Note n) async {
    await Db.deleteNote(n);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('Șters: ${n.title}', 'Deleted: ${n.title}')),
      action: SnackBarAction(
        label: tr('Anulează', 'Undo'),
        onPressed: () {
          n.id = null;
          Db.saveNote(n);
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _q.text.trim().toLowerCase();
    final filtered = _notes
        .where((n) => _cat == null || n.category == _cat)
        .where((n) => q.isEmpty || n.searchText.contains(q))
        .toList();
    final open = filtered.where((n) => !n.done).toList();
    final done = filtered.where((n) => n.done).toList();
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _q,
                autofocus: true,
                decoration: InputDecoration(
                    hintText: tr('Caută în notițe…', 'Search notes…'), border: InputBorder.none),
                onChanged: (_) => setState(() {}),
              )
            : Text(tr('Notițe', 'Notes')),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            tooltip: tr('Caută', 'Search'),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _q.clear();
            }),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _open(null),
        child: const Icon(Icons.add),
      ),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(tr('Toate', 'All')),
                  selected: _cat == null,
                  onSelected: (_) => setState(() => _cat = null),
                ),
              ),
              for (final c in categories.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(c.value),
                    selected: _cat == c.key,
                    onSelected: (_) => setState(() => _cat = c.key),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: open.isEmpty && done.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      q.isNotEmpty
                          ? tr('Nimic găsit pentru „$q”.', 'Nothing found for “$q”.')
                          : tr(
                              'Aici pui lucrurile fără dată fixă: idei, de cumpărat, liste de bifat.\n\n'
                                  'Poți face și poză la o foaie sau la tablă: textul se copiază singur în notiță.',
                              'Put things without a fixed date here: ideas, shopping, checklists.\n\n'
                                  'You can also photograph a page or a whiteboard: the text is copied into the note.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.outline),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                  children: [
                    for (final n in open) _tile(n, cs),
                    if (done.isNotEmpty)
                      ListTile(
                        title: Text(tr('Finalizate (${done.length})', 'Done (${done.length})'),
                            style: TextStyle(color: cs.outline)),
                        trailing: Icon(_showDone ? Icons.expand_less : Icons.expand_more),
                        onTap: () => setState(() => _showDone = !_showDone),
                      ),
                    if (_showDone) for (final n in done) _tile(n, cs),
                  ],
                ),
        ),
      ]),
    );
  }

  Widget _tile(Note n, ColorScheme cs) {
    final checked = n.items.where((i) => i.done).length;
    final sub = n.items.isNotEmpty
        ? '☑ $checked/${n.items.length} · ${n.items.where((i) => !i.done).take(3).map((i) => i.text).join(', ')}'
        : n.body;
    return Dismissible(
      key: ValueKey('note-${n.id}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: cs.errorContainer,
        child: Icon(Icons.delete_outline, color: cs.onErrorContainer),
      ),
      onDismissed: (_) => _remove(n),
      child: Card(
        child: ListTile(
          leading: Checkbox(value: n.done, onChanged: (_) => _toggle(n)),
          title: Text(
            n.title,
            style: TextStyle(
              decoration: n.done ? TextDecoration.lineThrough : null,
              color: n.done ? cs.outline : null,
            ),
          ),
          subtitle: sub.isEmpty ? null : Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (n.eventId != null) const Icon(Icons.event_note_outlined, size: 18),
            if (n.images.isNotEmpty) const Icon(Icons.photo_outlined, size: 18),
            if (n.pinned) const Icon(Icons.push_pin, size: 18),
            const SizedBox(width: 4),
            CircleAvatar(radius: 5, backgroundColor: catColor(n.category)),
          ]),
          onTap: () => _open(n),
        ),
      ),
    );
  }
}

class NoteEditPage extends StatefulWidget {
  final Note? note;

  /// Pentru o notiță nouă legată de un eveniment.
  final int? eventId;
  const NoteEditPage({super.key, this.note, this.eventId});
  @override
  State<NoteEditPage> createState() => _NoteEditPageState();
}

class _NoteEditPageState extends State<NoteEditPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late String _cat;
  late bool _pinned;
  late List<String> _imgs;
  late List<CheckItem> _items;
  late bool _checklist;
  final _newItem = TextEditingController();
  bool _ocrBusy = false;
  Event? _event;

  @override
  void initState() {
    super.initState();
    final n = widget.note;
    _title = TextEditingController(text: n?.title ?? '');
    _body = TextEditingController(text: n?.body ?? '');
    _cat = n?.category ?? 'altele';
    _pinned = n?.pinned ?? false;
    _imgs = List.of(n?.images ?? <String>[]);
    _items = [for (final i in n?.items ?? <CheckItem>[]) CheckItem(i.text, done: i.done)];
    _checklist = _items.isNotEmpty;
    final eid = n?.eventId ?? widget.eventId;
    if (eid != null) {
      Db.event(eid).then((e) {
        if (mounted) setState(() => _event = e);
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _newItem.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    var title = _title.text.trim();
    if (_newItem.text.trim().isNotEmpty) {
      _items.add(CheckItem(_newItem.text.trim()));
    }
    if (title.isEmpty) {
      final b = _body.text.trim();
      if (b.isEmpty && _imgs.isEmpty && _items.isEmpty) {
        Navigator.pop(context);
        return;
      }
      title = b.isNotEmpty
          ? b.split('\n').first
          : _items.isNotEmpty
              ? tr('Listă', 'List')
              : tr('Notiță', 'Note');
      if (title.length > 60) title = '${title.substring(0, 60)}…';
    }
    final n = widget.note ?? Note(title: '');
    n
      ..title = title
      ..body = _body.text.trim()
      ..category = _cat
      ..pinned = _pinned
      ..images = _imgs
      ..items = _checklist ? _items : []
      ..eventId = n.eventId ?? widget.eventId;
    await Db.saveNote(n);
    if (mounted) Navigator.pop(context);
  }

  /// Poză → text (OCR pe telefon), adăugat în notiță.
  Future<void> _ocr() async {
    final list = await Photos.pick(context);
    if (list.isEmpty) return;
    setState(() => _ocrBusy = true);
    try {
      final (text, _) = await Ocr.read(list.first);
      if (text.trim().isEmpty) {
        _snack(tr('N-am găsit text în poză.', 'No text found in the photo.'));
        return;
      }
      setState(() {
        if (_checklist) {
          for (final l in text.split('\n')) {
            final t = l.replaceFirst(RegExp(r'^[\s\-•*☐□]+'), '').trim();
            if (t.isNotEmpty) _items.add(CheckItem(t));
          }
        } else {
          _body.text = _body.text.trim().isEmpty ? text.trim() : '${_body.text.trim()}\n\n${text.trim()}';
        }
        _imgs.add(list.first);
      });
    } catch (e) {
      _snack(tr('Nu am putut citi poza: $e', 'Could not read the photo: $e'));
    } finally {
      if (mounted) setState(() => _ocrBusy = false);
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void _setChecklist(bool v) {
    setState(() {
      if (v && _items.isEmpty) {
        // Rândurile din text devin elemente de bifat.
        for (final l in _body.text.split('\n')) {
          final t = l.replaceFirst(RegExp(r'^[\s\-•*]+'), '').trim();
          if (t.isNotEmpty) _items.add(CheckItem(t));
        }
        _body.clear();
      } else if (!v && _items.isNotEmpty) {
        final text = _items.map((i) => '${i.done ? '✓' : '-'} ${i.text}').join('\n');
        _body.text = _body.text.trim().isEmpty ? text : '${_body.text.trim()}\n$text';
        _items.clear();
      }
      _checklist = v;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.note == null ? tr('Notiță nouă', 'New note') : tr('Notiță', 'Note')),
        actions: [
          IconButton(
            tooltip: _pinned
                ? tr('Desprinde', 'Unpin')
                : tr('Fixează sus (apare în rezumatul de dimineață)', 'Pin (shows in the morning summary)'),
            icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined),
            onPressed: () => setState(() => _pinned = !_pinned),
          ),
          if (widget.note != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                await Db.deleteNote(widget.note!);
                if (context.mounted) Navigator.pop(context);
              },
            ),
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_event != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.event_note_outlined),
                title: Text(_event!.title),
                subtitle: Text('${dayLabel(_event!.start)} · ${_event!.timeLabel}'),
              ),
            ),
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            style: Theme.of(context).textTheme.titleMedium,
            decoration: InputDecoration(hintText: tr('Titlu', 'Title'), border: InputBorder.none),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.checklist),
            title: Text(tr('Listă de bifat', 'Checklist')),
            value: _checklist,
            onChanged: _setChecklist,
          ),
          if (_checklist) ...[
            for (final it in List.of(_items))
              Row(children: [
                Checkbox(value: it.done, onChanged: (v) => setState(() => it.done = v ?? false)),
                Expanded(
                  child: Text(it.text,
                      style: TextStyle(
                          decoration: it.done ? TextDecoration.lineThrough : null,
                          color: it.done ? Theme.of(context).colorScheme.outline : null)),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() => _items.remove(it)),
                ),
              ]),
            Row(children: [
              const SizedBox(width: 12),
              const Icon(Icons.add, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _newItem,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                      hintText: tr('Adaugă element', 'Add item'), border: InputBorder.none),
                  onSubmitted: (v) {
                    if (v.trim().isEmpty) return;
                    setState(() {
                      _items.add(CheckItem(v.trim()));
                      _newItem.clear();
                    });
                  },
                ),
              ),
            ]),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _body,
            minLines: _checklist ? 2 : 6,
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
                hintText: _checklist ? tr('Detalii (opțional)', 'Details (optional)') : tr('Scrie aici…', 'Write here…'),
                border: InputBorder.none),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in categories.entries)
              ChoiceChip(
                avatar: CircleAvatar(radius: 5, backgroundColor: catColor(c.key)),
                label: Text(c.value),
                selected: _cat == c.key,
                onSelected: (_) => setState(() => _cat = c.key),
              ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Text(tr('Poze', 'Photos'), style: Theme.of(context).textTheme.titleSmall),
            const Spacer(),
            TextButton.icon(
              icon: _ocrBusy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.document_scanner_outlined),
              label: Text(tr('Text din poză', 'Text from photo')),
              onPressed: _ocrBusy ? null : _ocr,
            ),
            TextButton.icon(
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(tr('Adaugă', 'Add')),
              onPressed: () async {
                final list = await Photos.pick(context);
                if (list.isNotEmpty) setState(() => _imgs.addAll(list));
              },
            ),
          ]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final img in _imgs)
              PhotoThumb(img, size: 96, onRemove: () => setState(() => _imgs.remove(img))),
          ]),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: Text(tr('Salvează', 'Save'))),
        ],
      ),
    );
  }
}
