import 'package:flutter/material.dart';

import '../db.dart';
import '../models.dart';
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
      content: Text('Șters: ${n.title}'),
      action: SnackBarAction(
        label: 'Anulează',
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
    final filtered =
        _notes.where((n) => _cat == null || n.category == _cat).toList();
    final open = filtered.where((n) => !n.done).toList();
    final done = filtered.where((n) => n.done).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Notițe')),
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
                  label: const Text('Toate'),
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
                      'Aici pui lucrurile fără dată fixă: idei, de cumpărat, '
                      'de făcut „cândva”.\n\nPoți să-i scrii și asistentului: '
                      '„notează că trebuie să cumpăr un cablu USB-C”.',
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
                        title: Text('Finalizate (${done.length})',
                            style: TextStyle(color: cs.outline)),
                        trailing: Icon(
                            _showDone ? Icons.expand_less : Icons.expand_more),
                        onTap: () => setState(() => _showDone = !_showDone),
                      ),
                    if (_showDone) for (final n in done) _tile(n, cs),
                  ],
                ),
        ),
      ]),
    );
  }

  Widget _tile(Note n, ColorScheme cs) => Dismissible(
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
            subtitle: n.body.isEmpty
                ? null
                : Text(n.body, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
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

class NoteEditPage extends StatefulWidget {
  final Note? note;
  const NoteEditPage({super.key, this.note});
  @override
  State<NoteEditPage> createState() => _NoteEditPageState();
}

class _NoteEditPageState extends State<NoteEditPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late String _cat;
  late bool _pinned;
  late List<String> _imgs;

  @override
  void initState() {
    super.initState();
    final n = widget.note;
    _title = TextEditingController(text: n?.title ?? '');
    _body = TextEditingController(text: n?.body ?? '');
    _cat = n?.category ?? 'altele';
    _pinned = n?.pinned ?? false;
    _imgs = List.of(n?.images ?? <String>[]);
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    var title = _title.text.trim();
    if (title.isEmpty) {
      final b = _body.text.trim();
      if (b.isEmpty && _imgs.isEmpty) {
        Navigator.pop(context);
        return;
      }
      title = b.isEmpty ? 'Notiță' : b.split('\n').first;
      if (title.length > 60) title = '${title.substring(0, 60)}…';
    }
    final n = widget.note ?? Note(title: '');
    n
      ..title = title
      ..body = _body.text.trim()
      ..category = _cat
      ..pinned = _pinned
      ..images = _imgs;
    await Db.saveNote(n);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.note == null ? 'Notiță nouă' : 'Notiță'),
        actions: [
          IconButton(
            tooltip: _pinned ? 'Desprinde' : 'Fixează sus (apare în rezumatul de dimineață)',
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
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            style: Theme.of(context).textTheme.titleMedium,
            decoration: const InputDecoration(
                hintText: 'Titlu', border: InputBorder.none),
          ),
          TextField(
            controller: _body,
            minLines: 6,
            maxLines: null,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                hintText: 'Scrie aici…', border: InputBorder.none),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 6, children: [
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
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final img in _imgs)
              PhotoThumb(img, size: 96, onRemove: () => setState(() => _imgs.remove(img))),
          ]),
          const SizedBox(height: 24),
          FilledButton(onPressed: _save, child: const Text('Salvează')),
        ],
      ),
    );
  }
}
