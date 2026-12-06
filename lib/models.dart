import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

const categories = {
  'job': 'Job',
  'master': 'Master',
  'personal': 'Personal',
  'altele': 'Altele',
};

Color catColor(String c) {
  switch (c) {
    case 'job':
      return const Color(0xFF1C7ED6);
    case 'master':
      return const Color(0xFF7048E8);
    case 'personal':
      return const Color(0xFF37B24D);
    default:
      return const Color(0xFF868E96);
  }
}

const reminderOptions = {
  0: 'La ora începerii',
  5: '5 min înainte',
  15: '15 min înainte',
  30: '30 min înainte',
  60: '1 oră înainte',
  120: '2 ore înainte',
  1440: '1 zi înainte',
};

String hm(DateTime d) => DateFormat('HH:mm').format(d);
String dayLabel(DateTime d) => DateFormat('EEE d MMM', 'ro').format(d);

class Event {
  int? id;
  String title;
  DateTime start;
  DateTime? end;
  bool priority;
  int reminderMinutes;
  String notes;
  String category;
  List<String> images;

  /// De unde vine: 'manual', 'chat', 'email' sau 'recurent'.
  String source;

  /// ID-ul evenimentului în Google Calendar (dacă e sincronizat).
  int? extId;

  /// Pentru apariții generate dintr-o regulă recurentă (nu sunt în tabelul events).
  int? ruleId;

  bool get fromEmail => source == 'email';
  bool get recurring => ruleId != null;

  /// Sfârșitul efectiv (1 oră implicit dacă nu are oră de sfârșit).
  DateTime get effectiveEnd => end ?? start.add(const Duration(hours: 1));

  /// Copie independentă (pentru „Anulează” după o modificare).
  Event copy() => Event.fromMap(toMap())..ruleId = ruleId;

  bool overlaps(Event o) =>
      start.isBefore(o.effectiveEnd) && o.start.isBefore(effectiveEnd);

  Event({
    this.extId,
    this.ruleId,
    this.source = 'manual',
    this.id,
    required this.title,
    required this.start,
    this.end,
    this.priority = false,
    this.reminderMinutes = 30,
    this.notes = '',
    this.category = 'altele',
    List<String>? images,
  }) : images = images ?? [];

  String get timeLabel => end == null ? hm(start) : '${hm(start)}–${hm(end!)}';

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'start_ms': start.millisecondsSinceEpoch,
        'end_ms': end?.millisecondsSinceEpoch,
        'priority': priority ? 1 : 0,
        'reminder': reminderMinutes,
        'notes': notes,
        'category': category,
        'images': jsonEncode(images),
        'source': source,
        'ext_id': extId,
      };

  factory Event.fromMap(Map<String, Object?> m) => Event(
        id: m['id'] as int?,
        title: m['title'] as String,
        start: DateTime.fromMillisecondsSinceEpoch(m['start_ms'] as int),
        end: m['end_ms'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['end_ms'] as int),
        priority: (m['priority'] as int) == 1,
        reminderMinutes: (m['reminder'] as int?) ?? 30,
        notes: (m['notes'] as String?) ?? '',
        category: (m['category'] as String?) ?? 'altele',
        images: (jsonDecode((m['images'] as String?) ?? '[]') as List)
            .cast<String>()
            .toList(),
        source: (m['source'] as String?) ?? 'manual',
        extId: m['ext_id'] as int?,
      );
}

const weekdayShort = ['L', 'Ma', 'Mi', 'J', 'V', 'S', 'D'];

/// Regulă recurentă: ex. „Job, L–V 10:00–16:00, doar săptămânile pare”.
class Rule {
  int? id;
  String title;
  String category;

  /// Bitmask zile: bit 0 = luni … bit 6 = duminică.
  int days;

  /// 0 = în fiecare săptămână, 1 = doar pare, 2 = doar impare.
  int parity;
  int startMin;
  int endMin;
  bool priority;
  int reminderMinutes;
  bool active;
  DateTime? from;
  DateTime? until;

  /// Zile sărite (yyyy-MM-dd), ex. concediu sau deplasare.
  List<String> skip;
  int? extId;

  Rule({
    this.id,
    required this.title,
    this.category = 'job',
    this.days = 0x1F,
    this.parity = 0,
    this.startMin = 600,
    this.endMin = 960,
    this.priority = false,
    this.reminderMinutes = 30,
    this.active = true,
    this.from,
    this.until,
    List<String>? skip,
    this.extId,
  }) : skip = skip ?? [];

  bool hasDay(int weekday) => days & (1 << (weekday - 1)) != 0;

  static String fmtMin(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  String get timeLabel => '${fmtMin(startMin)}–${fmtMin(endMin)}';

  String get daysLabel {
    if (days == 0x1F) return 'L–V';
    if (days == 0x60) return 'S–D';
    if (days == 0x7F) return 'zilnic';
    return [for (var i = 0; i < 7; i++) if (days & (1 << i) != 0) weekdayShort[i]]
        .join(', ');
  }

  String get parityLabel =>
      parity == 1 ? 'săpt. pare' : parity == 2 ? 'săpt. impare' : 'în fiecare săpt.';

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'category': category,
        'days': days,
        'parity': parity,
        'start_min': startMin,
        'end_min': endMin,
        'priority': priority ? 1 : 0,
        'reminder': reminderMinutes,
        'active': active ? 1 : 0,
        'from_ms': from?.millisecondsSinceEpoch,
        'until_ms': until?.millisecondsSinceEpoch,
        'skip': jsonEncode(skip),
        'ext_id': extId,
      };

  factory Rule.fromMap(Map<String, Object?> m) => Rule(
        id: m['id'] as int?,
        title: (m['title'] as String?) ?? '',
        category: (m['category'] as String?) ?? 'job',
        days: (m['days'] as int?) ?? 0x1F,
        parity: (m['parity'] as int?) ?? 0,
        startMin: (m['start_min'] as int?) ?? 600,
        endMin: (m['end_min'] as int?) ?? 960,
        priority: (m['priority'] as int? ?? 0) == 1,
        reminderMinutes: (m['reminder'] as int?) ?? 30,
        active: (m['active'] as int? ?? 1) == 1,
        from: m['from_ms'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['from_ms'] as int),
        until: m['until_ms'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['until_ms'] as int),
        skip: (jsonDecode((m['skip'] as String?) ?? '[]') as List)
            .cast<String>()
            .toList(),
        extId: m['ext_id'] as int?,
      );
}

/// Notiță fără dată: idei, de cumpărat, de făcut „cândva”.
class Note {
  int? id;
  String title;
  String body;
  String category;
  bool done;
  bool pinned;
  List<String> images;
  String source;
  DateTime created;
  DateTime updated;

  Note({
    this.id,
    required this.title,
    this.body = '',
    this.category = 'altele',
    this.done = false,
    this.pinned = false,
    List<String>? images,
    this.source = 'manual',
    DateTime? created,
    DateTime? updated,
  })  : images = images ?? [],
        created = created ?? DateTime.now(),
        updated = updated ?? DateTime.now();

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'category': category,
        'done': done ? 1 : 0,
        'pinned': pinned ? 1 : 0,
        'images': jsonEncode(images),
        'source': source,
        'created_ms': created.millisecondsSinceEpoch,
        'updated_ms': updated.millisecondsSinceEpoch,
      };

  factory Note.fromMap(Map<String, Object?> m) => Note(
        id: m['id'] as int?,
        title: (m['title'] as String?) ?? '',
        body: (m['body'] as String?) ?? '',
        category: (m['category'] as String?) ?? 'altele',
        done: (m['done'] as int? ?? 0) == 1,
        pinned: (m['pinned'] as int? ?? 0) == 1,
        images: (jsonDecode((m['images'] as String?) ?? '[]') as List)
            .cast<String>()
            .toList(),
        source: (m['source'] as String?) ?? 'manual',
        created: DateTime.fromMillisecondsSinceEpoch(m['created_ms'] as int),
        updated: DateTime.fromMillisecondsSinceEpoch(m['updated_ms'] as int),
      );
}
