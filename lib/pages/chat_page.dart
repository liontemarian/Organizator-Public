import 'package:flutter/material.dart';
import '../agenda.dart';
import '../ai.dart';
import '../db.dart';
import '../gemini.dart';
import '../l10n.dart';
import '../importer.dart';
import '../models.dart';
import '../photos.dart';

class ChatMsg {
  final bool user;
  final String text;
  final List<String> images;
  final List<Event> added;
  final List<Note> notes;
  final List<Rule> rules;
  final List<Event> deleted;
  final List<Rule> deletedRules;
  final String? parityNote;
  final List<(Event, Event)> updated;
  final List<(Rule, List<String>)> skipped;

  /// Suprapuneri pentru evenimentele adăugate (cheie: evenimentul).
  final Map<Event, String> clashes;
  ChatMsg(this.user, this.text,
      {List<String>? images,
      List<Event>? added,
      List<Note>? notes,
      Map<Event, String>? clashes,
      List<Rule>? rules,
      List<Event>? deleted,
      List<Rule>? deletedRules,
      this.parityNote,
      List<(Event, Event)>? updated,
      List<(Rule, List<String>)>? skipped})
      : images = images ?? [],
        added = added ?? [],
        notes = notes ?? [],
        clashes = clashes ?? {},
        rules = rules ?? [],
        deleted = deleted ?? [],
        deletedRules = deletedRules ?? [],
        updated = updated ?? [],
        skipped = skipped ?? [];

  /// Textul trimis lui Gemini ca istoric.
  String get historyText {
    if (user) return text;
    final ev = added.map((e) => '${dayLabel(e.start)} ${e.timeLabel} ${e.title}');
    final nt = notes.map((n) => 'notiță: ${n.title}');
    final rl = rules.map((r) => 'regulă R${r.id}: ${r.title} ${r.daysLabel} ${r.timeLabel} ${r.parityLabel}');
    final del = [...deleted.map((e) => e.title), ...deletedRules.map((r) => r.title)];
    final upd = updated.map((u) => '#${u.$1.id} ${u.$1.title} → ${dayLabel(u.$1.start)} ${u.$1.timeLabel}');
    final skp = skipped.map((s) => 'R${s.$1.id} ${s.$1.title} sărit pe ${s.$2.join(', ')}');
    final all = [...ev, ...nt, ...rl];
    var t = text;
    if (all.isNotEmpty) t += '\n(Adăugat: ${all.join('; ')})';
    if (del.isNotEmpty) t += '\n(Șters: ${del.join('; ')})';
    if (upd.isNotEmpty) t += '\n(Modificat: ${upd.join('; ')})';
    if (skp.isNotEmpty) t += '\n(${skp.join('; ')})';
    return t;
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _msgs = <ChatMsg>[];
  final _pending = <String>[];
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Conversația salvată rămâne și după ce închizi aplicația.
    Db.chatHistory().then((h) {
      if (!mounted || h.isEmpty) return;
      setState(() => _msgs.insertAll(0, [
            for (final (user, text, imgs) in h) ChatMsg(user, text, images: imgs),
          ]));
      _toBottom();
    });
  }

  /// Adaugă un mesaj în conversație și îl salvează.
  void _push(ChatMsg m) {
    _msgs.add(m);
    Db.addChat(m.user, m.user ? m.text : m.historyText, m.images);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut);
        }
      });

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (_busy || (text.isEmpty && _pending.isEmpty)) return;

    // Text cu program recurent (JSON) → import direct, fără Gemini.
    if (_pending.isEmpty && ScheduleImport.looksLike(text)) {
      setState(() {
        _push(ChatMsg(true, tr('📋 Program recurent (text lipit)', '📋 Recurring schedule (pasted text)')));
        _ctrl.clear();
        _busy = true;
      });
      try {
        final imp = ScheduleImport.parse(text);
        if (imp.rules.isEmpty) throw Exception(tr('n-am găsit nicio regulă în text', 'no rules found in the text'));
        final removed = await imp.apply();
        setState(() => _push(ChatMsg(false,
            tr('Am importat ${imp.rules.length} reguli de program recurent.',
                'Imported ${imp.rules.length} recurring schedule rules.'),
            rules: imp.rules,
            deleted: removed,
            parityNote: imp.weekEven == null ? null : _parityNote(imp.weekEven!))));
      } catch (e) {
        setState(() => _push(ChatMsg(false, tr('Nu am putut importa textul: $e', 'Could not import the text: $e'))));
      } finally {
        if (mounted) setState(() => _busy = false);
        _toBottom();
      }
      return;
    }

    final cfg = await AiConfig.load();
    if (!cfg.ready) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tr('Pune cheia AI în Setări → Asistent AI mai întâi.',
              'Add your AI key in Settings → AI assistant first.'))));
      return;
    }
    final perms = await AiPermissions.load();

    final imgs = List<String>.from(_pending);
    final history = _msgs
        .skip(_msgs.length > 4 ? _msgs.length - 4 : 0)
        .map((m) => HistoryTurn(m.user, m.historyText))
        .toList();

    setState(() {
      _push(ChatMsg(true, text, images: imgs));
      _pending.clear();
      _ctrl.clear();
      _busy = true;
    });
    _toBottom();

    try {
      final added = <Event>[];
      final prompt = text;

      final now = DateTime.now();
      final today = DateUtils.dateOnly(now);
      final rules = await Db.rules();
      final parity = await Parity.load();
      // Evenimente individuale pe 60 de zile (cu #id, ca să poată fi șterse)
      // + aparițiile recurente doar pe 2 săptămâni (să nu umflăm cererea).
      final single = await Db.range(today, today.add(const Duration(days: 30)));
      final occ = Agenda.occurrences(
          rules.where((r) => r.active).toList(), parity, today, today.add(const Duration(days: 3)));
      final upcoming = [...single, ...occ]..sort((a, b) => a.start.compareTo(b.start));
      final openNotes = await Db.notes(onlyOpen: true);
      final res = await Gemini.ask(
        cfg: cfg,
        history: history,
        text: prompt,
        images: imgs,
        upcoming: upcoming,
        openNotes: openNotes,
        rules: rules,
        thisWeekEven: parity.isEven(now),
      );
      // Permisiuni: ce nu are voie AI-ul să facă e ignorat (și i se spune utilizatorului).
      final blocked = <String>[];
      if (!perms.add && (res.events.isNotEmpty || res.rules.isNotEmpty || res.notes.isNotEmpty)) {
        blocked.add(tr('să adauge', 'add'));
        res.events.clear();
        res.rules.clear();
        res.notes.clear();
      }
      if (!perms.edit && (res.updateEvents.isNotEmpty || res.skipRuleDates.isNotEmpty)) {
        blocked.add(tr('să modifice', 'edit'));
        res.updateEvents.clear();
        res.skipRuleDates.clear();
      }
      if (!perms.delete && (res.deleteEvents.isNotEmpty || res.deleteRules.isNotEmpty)) {
        blocked.add(tr('să șteargă', 'delete'));
        res.deleteEvents.clear();
        res.deleteRules.clear();
      }
      // Confirmare înainte de ștergeri sau de multe modificări odată.
      final deletions = res.deleteEvents.length + res.deleteRules.length;
      final edits = res.updateEvents.length + res.skipRuleDates.length;
      if (perms.confirm && (deletions > 0 || edits > 3) && mounted) {
        final names = [
          for (final id in res.deleteEvents)
            ...single.where((e) => e.id == id).map((e) => '🗑 ${dayLabel(e.start)} ${e.title}'),
          for (final id in res.deleteRules)
            ...rules.where((r) => r.id == id).map((r) => '🗑 ⟳ ${r.title}'),
          for (final u in res.updateEvents)
            ...single.where((e) => '${e.id}' == '${u['id']}'.replaceAll(RegExp(r'[^0-9]'), ''))
                .map((e) => '✏️ ${e.title}'),
        ];
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('Confirmi modificările AI?', 'Confirm the AI changes?')),
            content: SingleChildScrollView(
                child: Text([
              if (deletions > 0) tr('Șterge $deletions element(e).', 'Deletes $deletions item(s).'),
              if (edits > 0) tr('Modifică $edits element(e).', 'Changes $edits item(s).'),
              '',
              ...names.take(12),
            ].join('\n'))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Nu', 'No'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Da, aplică', 'Yes, apply'))),
            ],
          ),
        );
        if (ok != true) {
          res.deleteEvents.clear();
          res.deleteRules.clear();
          res.updateEvents.clear();
          res.skipRuleDates.clear();
          blocked.add(tr('modificările refuzate de tine', 'the changes you declined'));
        }
      }
      if (res.thisWeekEven != null && perms.edit) await Parity.setCurrent(res.thisWeekEven!);
      final newRules = <Rule>[];
      for (final r in res.rules) {
        await Db.saveRule(r);
        newRules.add(r);
      }
      final deleted = <Event>[];
      for (final id in res.deleteEvents) {
        final hit = single.where((e) => e.id == id);
        if (hit.isEmpty) continue;
        await Db.delete(hit.first);
        deleted.add(hit.first);
      }
      final deletedRules = <Rule>[];
      for (final id in res.deleteRules) {
        final hit = rules.where((r) => r.id == id);
        if (hit.isEmpty) continue;
        await Db.deleteRule(hit.first);
        deletedRules.add(hit.first);
      }
      // Modificări la evenimente existente
      final updated = <(Event, Event)>[]; // (după, înainte)
      for (final u in res.updateEvents) {
        final id = int.tryParse('${u['id']}'.replaceAll(RegExp(r'[^0-9]'), ''));
        final hit = single.where((e) => e.id == id);
        if (hit.isEmpty) continue;
        final e = hit.first;
        final before = e.copy();
        if (!Gemini.applyUpdate(e, u)) continue;
        await Db.save(e);
        updated.add((e, before));
      }
      // Zile sărite din programul recurent
      final skipped = <(Rule, List<String>)>[];
      for (final (rid, dates) in res.skipRuleDates) {
        final hit = rules.where((r) => r.id == rid);
        if (hit.isEmpty) continue;
        final r = hit.first;
        final add = dates.where((d) => !r.skip.contains(d)).toList();
        if (add.isEmpty) continue;
        r.skip
          ..addAll(add)
          ..sort();
        await Db.saveRule(r);
        skipped.add((r, add));
      }
      final clashes = <Event, String>{};
      for (final pe in res.events) {
        if (pe.attachPhoto) pe.event.images.addAll(imgs);
        pe.event.source = 'chat';
        final c = await Agenda.conflicts(pe.event);
        if (c.isNotEmpty) clashes[pe.event] = Agenda.conflictText(c);
        await Db.save(pe.event);
        added.add(pe.event);
      }
      final notes = <Note>[];
      for (final (n, attach) in res.notes) {
        if (attach) n.images.addAll(imgs);
        await Db.saveNote(n);
        notes.add(n);
      }
      // Istoricul acțiunilor AI (Setări → Asistent AI → Istoric).
      final log = [
        ...added.map((e) => '+ ${dayLabel(e.start)} ${e.timeLabel} ${e.title}'),
        ...notes.map((n) => '+ ${tr('notiță', 'note')}: ${n.title}'),
        ...newRules.map((r) => '+ ⟳ ${r.title} ${r.daysLabel} ${r.timeLabel}'),
        ...updated.map((u) => '✏️ ${u.$1.title} → ${dayLabel(u.$1.start)} ${u.$1.timeLabel}'),
        ...skipped.map((sk) => '⤼ ${sk.$1.title}: ${sk.$2.join(', ')}'),
        ...deleted.map((e) => '🗑 ${dayLabel(e.start)} ${e.title}'),
        ...deletedRules.map((r) => '🗑 ⟳ ${r.title}'),
      ];
      if (log.isNotEmpty) await Db.addAiLog(log.join('\n'));
      final reply = (res.reply.isEmpty ? tr('Gata.', 'Done.') : res.reply) +
          (blocked.isEmpty
              ? ''
              : tr('\n\n🔒 Nu am voie ${blocked.join(', ')} (Setări → Asistent AI → Permisiuni).',
                  '\n\n🔒 Not allowed to ${blocked.join(', ')} (Settings → AI assistant → Permissions).'));
      setState(() => _push(ChatMsg(false, reply,
          added: added,
          notes: notes,
          clashes: clashes,
          rules: newRules,
          deleted: deleted,
          deletedRules: deletedRules,
          updated: updated,
          skipped: skipped,
          parityNote: res.thisWeekEven == null ? null : _parityNote(res.thisWeekEven!))));
    } catch (err) {
      setState(() => _push(ChatMsg(false, tr('Eroare: $err', 'Error: $err'))));
    } finally {
      if (mounted) setState(() => _busy = false);
      _toBottom();
    }
  }

  String _parityNote(bool even) => even
      ? tr('Săptămâna aceasta e setată ca pară.', 'This week is set as even.')
      : tr('Săptămâna aceasta e setată ca impară.', 'This week is set as odd.');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Asistent', 'Assistant')),
        actions: [
          if (_msgs.isNotEmpty)
            IconButton(
              tooltip: tr('Conversație nouă', 'New conversation'),
              icon: const Icon(Icons.refresh),
              onPressed: () {
                setState(_msgs.clear);
                Db.clearChat();
              },
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _msgs.isEmpty
              ? _empty(cs)
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: _msgs.length + (_busy ? 1 : 0),
                  itemBuilder: (_, i) => i == _msgs.length
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: [
                            const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(strokeWidth: 2)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _msgs.isNotEmpty && _msgs.last.images.isNotEmpty
                                    ? tr('Citesc poza… la orare poate dura 1–2 minute.',
                                        'Reading the photo… timetables can take 1–2 minutes.')
                                    : tr('Mă gândesc…', 'Thinking…'),
                                style: TextStyle(color: cs.outline),
                              ),
                            ),
                          ]),
                        )
                      : _bubble(_msgs[i], cs),
                ),
        ),
        if (_pending.isNotEmpty)
          SizedBox(
            height: 84,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final p in _pending)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: PhotoThumb(p,
                        onRemove: () => setState(() => _pending.remove(p))),
                  ),
              ],
            ),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                icon: const Icon(Icons.add_photo_alternate_outlined),
                onPressed: _busy
                    ? null
                    : () async {
                        final list = await Photos.pick(context);
                        if (list.isNotEmpty) {
                          setState(() => _pending.addAll(list));
                        }
                      },
              ),
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: tr('Ex: joi la 18 am examen, e important', 'E.g. exam on Thursday at 6pm, important'),
                    filled: true,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                icon: const Icon(Icons.send),
                onPressed: _busy ? null : _send,
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _empty(ColorScheme cs) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.auto_awesome, size: 48, color: cs.primary),
            const SizedBox(height: 12),
            Text(
              tr(
                  'Scrie-mi ce ai de făcut sau trimite o poză\n(orar, afiș, bilet, programare).\n\n'
                      '„Luni-vineri job 10-16 și facultate 16-20 până la Crăciun”\n'
                      '„Mâine la 9 dentist, prioritar, anunță-mă cu o oră înainte”\n'
                      '„Ce am joi?”\n'
                      '„Mută dentistul de mâine la 11”\n'
                      '„Notează să cumpăr un cablu USB-C”\n\n'
                      'Folosește cheia ta AI (Setări → Asistent AI).',
                  'Tell me what you need to do or send a photo\n(timetable, poster, ticket, appointment).\n\n'
                      '“Mon–Fri work 10–16 and classes 16–20 until Christmas”\n'
                      '“Dentist tomorrow at 9, important, remind me an hour before”\n'
                      '“What do I have on Thursday?”\n'
                      '“Move tomorrow\'s dentist to 11”\n'
                      '“Note to buy a USB-C cable”\n\n'
                      'Uses your own AI key (Settings → AI assistant).'),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.outline),
            ),
          ]),
        ),
      );

  Widget _bubble(ChatMsg m, ColorScheme cs) {
    return Align(
      alignment: m.user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: m.user ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.images.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final p in m.images) PhotoThumb(p, size: 90),
                ]),
              ),
            if (m.text.isNotEmpty) SelectableText(m.text),
            for (final e in m.added) _addedCard(m, e, cs),
            for (final n in m.notes) _noteCard(m, n, cs),
            for (final r in m.rules) _ruleCard(m, r, cs),
            for (final u in m.updated) _updatedCard(m, u, cs),
            for (final sk in m.skipped) _skippedCard(m, sk, cs),
            if (m.deleted.isNotEmpty || m.deletedRules.isNotEmpty) _deletedCard(m, cs),
            if (m.parityNote != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('🗓️ ${m.parityNote}',
                    style: TextStyle(fontSize: 12, color: cs.outline)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _addedCard(ChatMsg m, Event e, ColorScheme cs) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border(
              left: BorderSide(
                  color: e.priority ? Colors.red : catColor(e.category),
                  width: 4)),
        ),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${dayLabel(e.start)} · ${e.timeLabel}'
                  '${e.priority ? ' · ⭐' : ''}'
                  '${e.images.isNotEmpty ? ' · 📷' : ''}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
              if (m.clashes[e] != null)
                Text(tr('⚠️ Se suprapune cu: ${m.clashes[e]}', '⚠️ Overlaps with: ${m.clashes[e]}'),
                    style: const TextStyle(fontSize: 12, color: Colors.orange)),
            ]),
          ),
          TextButton(
            onPressed: () async {
              await Db.delete(e);
              setState(() => m.added.remove(e));
            },
            child: Text(tr('Anulează', 'Undo')),
          ),
        ]),
      );

  Widget _noteCard(ChatMsg m, Note n, ColorScheme cs) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: catColor(n.category), width: 4)),
        ),
        child: Row(children: [
          const Icon(Icons.sticky_note_2_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${tr('Notiță', 'Note')}${n.pinned ? ' · 📌' : ''}${n.images.isNotEmpty ? ' · 📷' : ''}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
            ]),
          ),
          TextButton(
            onPressed: () async {
              await Db.deleteNote(n);
              setState(() => m.notes.remove(n));
            },
            child: Text(tr('Anulează', 'Undo')),
          ),
        ]),
      );

  Widget _ruleCard(ChatMsg m, Rule r, ColorScheme cs) => Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: catColor(r.category), width: 4)),
        ),
        child: Row(children: [
          const Icon(Icons.repeat, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(
                  '${r.daysLabel} · ${r.timeLabel} · ${r.parityLabel}'
                  '${r.until != null ? ' · ${tr('până pe', 'until')} ${dayLabel(r.until!)}' : ''}'
                  '${r.skip.isNotEmpty ? ' · ${r.skip.length} ${tr('zile sărite', 'skipped days')}' : ''}'
                  '${r.priority ? ' · ⭐' : ''}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
            ]),
          ),
          TextButton(
            onPressed: () async {
              await Db.deleteRule(r);
              setState(() => m.rules.remove(r));
            },
            child: Text(tr('Anulează', 'Undo')),
          ),
        ]),
      );

  Widget _miniCard(ColorScheme cs, Color edge, IconData icon, String title,
          String sub, String action, Future<void> Function() onAction) =>
      Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: edge, width: 4)),
        ),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(sub, style: TextStyle(fontSize: 12, color: cs.outline)),
            ]),
          ),
          TextButton(onPressed: onAction, child: Text(action)),
        ]),
      );

  Widget _updatedCard(ChatMsg m, (Event, Event) u, ColorScheme cs) {
    final (after, before) = u;
    return _miniCard(
      cs,
      catColor(after.category),
      Icons.edit_calendar_outlined,
      after.title,
      '${tr('Modificat', 'Changed')}: ${dayLabel(before.start)} ${before.timeLabel} → ${dayLabel(after.start)} ${after.timeLabel}',
      tr('Anulează', 'Undo'),
      () async {
        before
          ..id = after.id
          ..extId = after.extId;
        await Db.save(before);
        setState(() => m.updated.remove(u));
      },
    );
  }

  Widget _skippedCard(ChatMsg m, (Rule, List<String>) sk, ColorScheme cs) {
    final (r, dates) = sk;
    return _miniCard(
      cs,
      catColor(r.category),
      Icons.event_busy,
      r.title,
      '${tr('Sărit pe', 'Skipped on')} ${dates.map((d) => dayLabel(DateTime.parse(d))).join(', ')}',
      tr('Anulează', 'Undo'),
      () async {
        r.skip.removeWhere(dates.contains);
        await Db.saveRule(r);
        setState(() => m.skipped.remove(sk));
      },
    );
  }

  Widget _deletedCard(ChatMsg m, ColorScheme cs) {
    final names = [
      ...m.deleted.map((e) => '${dayLabel(e.start)} ${e.title}'),
      ...m.deletedRules.map((r) => '⟳ ${r.title}'),
    ];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: cs.error, width: 4)),
      ),
      child: Row(children: [
        const Icon(Icons.delete_outline, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${tr('Șterse', 'Deleted')} (${names.length}): ${names.take(6).join(', ')}${names.length > 6 ? '…' : ''}',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        TextButton(
          onPressed: () async {
            for (final e in m.deleted) {
              e.id = null;
              e.extId = null;
              await Db.save(e);
            }
            for (final r in m.deletedRules) {
              r.id = null;
              r.extId = null;
              await Db.saveRule(r);
            }
            setState(() {
              m.deleted.clear();
              m.deletedRules.clear();
            });
          },
          child: Text(tr('Restaurează', 'Restore')),
        ),
      ]),
    );
  }
}
