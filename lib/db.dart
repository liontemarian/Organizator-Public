import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'cal_sync.dart';
import 'hooks.dart';
import 'models.dart';
import 'notifications.dart';

class Db {
  static Database? _db;

  /// Crește la fiecare modificare, ca ecranele să se reîncarce.
  static final changed = ValueNotifier<int>(0);

  static Future<String> path() async =>
      p.join(await getDatabasesPath(), 'organizator.db');

  static Future<Database> _get() async {
    return _db ??= await openDatabase(
      await path(),
      version: 5,
      onUpgrade: (d, oldV, newV) async {
        if (oldV < 2) {
          await d.execute(
              "ALTER TABLE events ADD COLUMN source TEXT DEFAULT 'manual'");
        }
        if (oldV < 3) {
          await d.execute('ALTER TABLE events ADD COLUMN ext_id INTEGER');
          await d.execute(_notesTable);
          await d.execute(_rulesTable);
        }
        if (oldV < 4) {
          await d.execute(_eventsIndex);
          await d.execute(_chatTable);
        }
        if (oldV < 5) {
          for (final sql in [
            "ALTER TABLE notes ADD COLUMN items TEXT DEFAULT '[]'",
            'ALTER TABLE notes ADD COLUMN event_id INTEGER',
          ]) {
            try {
              await d.execute(sql);
            } catch (_) {} // coloana există deja
          }
          await d.execute(_aiLogTable);
        }
      },
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE events(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            start_ms INTEGER NOT NULL,
            end_ms INTEGER,
            priority INTEGER NOT NULL DEFAULT 0,
            reminder INTEGER NOT NULL DEFAULT 30,
            notes TEXT,
            category TEXT,
            images TEXT,
            source TEXT DEFAULT 'manual',
            ext_id INTEGER
          )''');
        await d.execute(_notesTable);
        await d.execute(_rulesTable);
        await d.execute(_eventsIndex);
        await d.execute(_chatTable);
        await d.execute(_aiLogTable);
      },
    );
  }

  /// Istoricul acțiunilor făcute de asistentul AI.
  static const _aiLogTable = '''
    CREATE TABLE IF NOT EXISTS ai_log(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      created_ms INTEGER NOT NULL,
      text TEXT NOT NULL
    )''';

  static Future<void> addAiLog(String text) async {
    final d = await _get();
    await d.insert('ai_log', {
      'created_ms': DateTime.now().millisecondsSinceEpoch,
      'text': text,
    });
    await d.execute(
        'DELETE FROM ai_log WHERE id NOT IN (SELECT id FROM ai_log ORDER BY id DESC LIMIT 300)');
  }

  static Future<List<(DateTime, String)>> aiLog() async {
    final rows = await (await _get()).query('ai_log', orderBy: 'id DESC');
    return [
      for (final r in rows)
        (
          DateTime.fromMillisecondsSinceEpoch(r['created_ms'] as int),
          (r['text'] as String?) ?? ''
        )
    ];
  }

  static Future<void> clearAiLog() async {
    await (await _get()).delete('ai_log');
  }

  /// Șterge TOATE datele din baza de date (evenimente, program, notițe, chat, istoric).
  static Future<void> wipe() async {
    final d = await _get();
    for (final t in ['events', 'rules', 'notes', 'chat', 'ai_log']) {
      await d.delete(t);
    }
    _changed();
  }

  static const _eventsIndex =
      'CREATE INDEX IF NOT EXISTS idx_events_start ON events(start_ms)';

  /// Istoricul conversației cu asistentul (rămâne și după închiderea aplicației).
  static const _chatTable = '''
    CREATE TABLE IF NOT EXISTS chat(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user INTEGER NOT NULL,
      text TEXT NOT NULL,
      images TEXT,
      created_ms INTEGER NOT NULL
    )''';

  // ---------------- Chat ----------------

  static Future<void> addChat(bool user, String text, List<String> images) async {
    final d = await _get();
    await d.insert('chat', {
      'user': user ? 1 : 0,
      'text': text,
      'images': jsonEncode(images),
      'created_ms': DateTime.now().millisecondsSinceEpoch,
    });
    // Păstrăm doar ultimele 60 de mesaje.
    await d.execute(
        'DELETE FROM chat WHERE id NOT IN (SELECT id FROM chat ORDER BY id DESC LIMIT 60)');
  }

  static Future<List<(bool, String, List<String>)>> chatHistory() async {
    final rows = await (await _get()).query('chat', orderBy: 'id ASC');
    return [
      for (final r in rows)
        (
          (r['user'] as int) == 1,
          (r['text'] as String?) ?? '',
          (jsonDecode((r['images'] as String?) ?? '[]') as List).cast<String>(),
        )
    ];
  }

  static Future<void> clearChat() async {
    await (await _get()).delete('chat');
  }

  /// Închide baza (folosit la restaurarea unui backup).
  static Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  static const _notesTable = '''
    CREATE TABLE IF NOT EXISTS notes(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      body TEXT,
      category TEXT,
      done INTEGER NOT NULL DEFAULT 0,
      pinned INTEGER NOT NULL DEFAULT 0,
      images TEXT,
      source TEXT DEFAULT 'manual',
      created_ms INTEGER NOT NULL,
      updated_ms INTEGER NOT NULL,
      items TEXT DEFAULT '[]',
      event_id INTEGER
    )''';

  static const _rulesTable = '''
    CREATE TABLE IF NOT EXISTS rules(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      category TEXT,
      days INTEGER NOT NULL,
      parity INTEGER NOT NULL DEFAULT 0,
      start_min INTEGER NOT NULL,
      end_min INTEGER NOT NULL,
      priority INTEGER NOT NULL DEFAULT 0,
      reminder INTEGER NOT NULL DEFAULT 30,
      active INTEGER NOT NULL DEFAULT 1,
      from_ms INTEGER,
      until_ms INTEGER,
      skip TEXT,
      ext_id INTEGER
    )''';

  static void _changed() {
    changed.value++;
    Hooks.afterChange();
  }

  // ---------------- Evenimente ----------------

  static Future<void> save(Event e) async {
    final d = await _get();
    if (e.id == null) {
      final m = e.toMap()..remove('id');
      e.id = await d.insert('events', m);
    } else {
      await d.update('events', e.toMap(), where: 'id = ?', whereArgs: [e.id]);
    }
    try {
      await Notif.schedule(e);
    } catch (err) {
      debugPrint('Notificare neprogramată: $err');
    }
    final ext = await CalSync.upsertEvent(e);
    if (ext != null && ext != e.extId) {
      e.extId = ext;
      await d.update('events', {'ext_id': ext}, where: 'id = ?', whereArgs: [e.id]);
    }
    _changed();
  }

  static Future<void> delete(Event e) async {
    if (e.id == null) return;
    await Notif.cancel(e.id!);
    await CalSync.delete(e.extId);
    await (await _get()).delete('events', where: 'id = ?', whereArgs: [e.id]);
    _changed();
  }

  static Future<List<Event>> range(DateTime from, DateTime to) async {
    final rows = await (await _get()).query(
      'events',
      where: 'start_ms >= ? AND start_ms < ?',
      whereArgs: [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch],
      orderBy: 'start_ms',
    );
    return rows.map(Event.fromMap).toList();
  }

  // ---------------- Reguli recurente ----------------

  static Future<List<Rule>> rules({bool onlyActive = false}) async {
    final rows = await (await _get()).query(
      'rules',
      where: onlyActive ? 'active = 1' : null,
      orderBy: 'start_min',
    );
    return rows.map(Rule.fromMap).toList();
  }

  static Future<void> saveRule(Rule r) async {
    final d = await _get();
    if (r.id == null) {
      final m = r.toMap()..remove('id');
      r.id = await d.insert('rules', m);
    } else {
      await d.update('rules', r.toMap(), where: 'id = ?', whereArgs: [r.id]);
    }
    final ext = await CalSync.upsertRule(r);
    if (ext != null && ext != r.extId) {
      r.extId = ext;
      await d.update('rules', {'ext_id': ext}, where: 'id = ?', whereArgs: [r.id]);
    }
    _changed();
  }

  static Future<void> deleteRule(Rule r) async {
    if (r.id == null) return;
    await CalSync.delete(r.extId);
    await (await _get()).delete('rules', where: 'id = ?', whereArgs: [r.id]);
    _changed();
  }

  static Future<void> setExtId(String table, int id, int? ext) async {
    await (await _get())
        .update(table, {'ext_id': ext}, where: 'id = ?', whereArgs: [id]);
  }

  // ---------------- Notițe ----------------

  static Future<void> saveNote(Note n) async {
    final d = await _get();
    n.updated = DateTime.now();
    if (n.id == null) {
      final m = n.toMap()..remove('id');
      n.id = await d.insert('notes', m);
    } else {
      await d.update('notes', n.toMap(), where: 'id = ?', whereArgs: [n.id]);
    }
    _changed();
  }

  static Future<void> deleteNote(Note n) async {
    if (n.id == null) return;
    await (await _get()).delete('notes', where: 'id = ?', whereArgs: [n.id]);
    _changed();
  }

  static Future<List<Note>> notesForEvent(int eventId) async {
    final rows = await (await _get()).query('notes',
        where: 'event_id = ?', whereArgs: [eventId], orderBy: 'updated_ms DESC');
    return rows.map(Note.fromMap).toList();
  }

  static Future<Event?> event(int id) async {
    final rows =
        await (await _get()).query('events', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Event.fromMap(rows.first);
  }

  /// Nefinalizate primele, fixate sus, cele mai recente sus.
  static Future<List<Note>> notes({bool onlyOpen = false}) async {
    final rows = await (await _get()).query(
      'notes',
      where: onlyOpen ? 'done = 0' : null,
      orderBy: 'done ASC, pinned DESC, updated_ms DESC',
    );
    return rows.map(Note.fromMap).toList();
  }
}
