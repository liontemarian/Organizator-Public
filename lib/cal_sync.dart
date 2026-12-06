import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agenda.dart';
import 'db.dart';
import 'l10n.dart';
import 'models.dart';

class DeviceCalendar {
  final int id;
  final String name;
  final String account;
  DeviceCalendar(this.id, this.name, this.account);
  bool get isGoogle => account.contains('@');
  String get label => account.isEmpty || account == name ? name : '$name ($account)';
}

/// Scrie evenimentele în calendarul telefonului. Dacă alegi calendarul contului
/// Google, Android le sincronizează automat în Google Calendar (și pe laptop).
/// Sens unic: aplicația → Google Calendar.
class CalSync {
  static const _ch = MethodChannel('organizator/native');

  static Future<int?> calendarId() async {
    final p = await SharedPreferences.getInstance();
    if (!(p.getBool('cal_sync_on') ?? false)) return null;
    return p.getInt('cal_sync_id');
  }

  static Future<bool> requestPermission() async =>
      await _ch.invokeMethod<bool>('calPermission') ?? false;

  static Future<List<DeviceCalendar>> calendars() async {
    final list = await _ch.invokeMethod<List>('calList') ?? [];
    return list
        .map((m) => DeviceCalendar((m['id'] as num).toInt(),
            (m['name'] ?? '').toString(), (m['account'] ?? '').toString()))
        .toList();
  }

  static String _desc(String notes, String origin) =>
      [if (notes.isNotEmpty) notes, origin].join('\n\n');

  /// Returnează ID-ul din calendar sau null dacă sincronizarea e oprită / a eșuat.
  static Future<int?> upsertEvent(Event e) async {
    final cal = await calendarId();
    if (cal == null) return null;
    try {
      return await _ch.invokeMethod<int>('calUpsert', {
        'calId': cal,
        'eventId': e.extId,
        'title': '${e.priority ? '⭐ ' : ''}${e.title}',
        'description': _desc(e.notes, tr('Adăugat din Organizator', 'Added from Organizator')),
        'start': e.start.millisecondsSinceEpoch,
        'end': e.effectiveEnd.millisecondsSinceEpoch,
      });
    } catch (err) {
      debugPrint('CalSync: $err');
      return null; // ex. în fundal (fără activitate) → se reia la deschiderea aplicației
    }
  }

  static const _byDay = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  static final _utc = DateFormat("yyyyMMdd'T'HHmmss'Z'");

  static Future<int?> upsertRule(Rule r) async {
    final cal = await calendarId();
    if (cal == null) return null;
    if (!r.active) {
      await delete(r.extId);
      if (r.id != null) await Db.setExtId('rules', r.id!, null);
      return null;
    }
    // Prima apariție validă (zi + paritate) de la începutul săptămânii curente.
    final parity = await Parity.load();
    var d = Parity.mondayOf(r.from ?? DateTime.now());
    DateTime? first;
    for (var i = 0; i < 21; i++) {
      final day = DateTime(d.year, d.month, d.day + i);
      if (r.hasDay(day.weekday) && parity.matches(r, day)) {
        first = day;
        break;
      }
    }
    if (first == null) return null;
    final start = first.add(Duration(minutes: r.startMin));
    var dur = r.endMin - r.startMin;
    if (dur <= 0) dur += 24 * 60;

    final days = [for (var i = 0; i < 7; i++) if (r.days & (1 << i) != 0) _byDay[i]];
    var rrule =
        'FREQ=WEEKLY;INTERVAL=${r.parity == 0 ? 1 : 2};WKST=MO;BYDAY=${days.join(',')}';
    if (r.until != null) {
      final u = DateUtils.dateOnly(r.until!).add(const Duration(hours: 23, minutes: 59));
      rrule += ';UNTIL=${_utc.format(u.toUtc())}';
    }
    final ex = r.skip
        .map((k) => DateTime.tryParse(k))
        .whereType<DateTime>()
        .map((day) => _utc.format(day.add(Duration(minutes: r.startMin)).toUtc()))
        .join(',');
    try {
      return await _ch.invokeMethod<int>('calUpsert', {
        'calId': cal,
        'eventId': r.extId,
        'title': r.title,
        'description': 'Program recurent (${r.daysLabel}, ${r.parityLabel}) · Organizator',
        'start': start.millisecondsSinceEpoch,
        'rrule': rrule,
        'duration': 'PT${dur}M',
        'exdate': ex.isEmpty ? null : ex,
      });
    } catch (err) {
      debugPrint('CalSync regulă: $err');
      return null;
    }
  }

  static Future<void> delete(int? extId) async {
    if (extId == null) return;
    try {
      await _ch.invokeMethod('calDelete', {'eventId': extId});
    } catch (_) {}
  }

  /// Trimite tot ce nu e încă sincronizat (sau tot, dacă [all]).
  static Future<int> syncAll({bool all = false}) async {
    if (await calendarId() == null) return 0;
    var n = 0;
    final now = DateTime.now();
    final evs = await Db.range(now.subtract(const Duration(days: 30)),
        now.add(const Duration(days: 365)));
    for (final e in evs) {
      if (!all && e.extId != null) continue;
      final ext = await upsertEvent(e);
      if (ext != null) {
        await Db.setExtId('events', e.id!, ext);
        n++;
      }
    }
    for (final r in await Db.rules()) {
      if (!all && r.extId != null) continue;
      final ext = await upsertRule(r);
      if (ext != null) {
        await Db.setExtId('rules', r.id!, ext);
        n++;
      }
    }
    return n;
  }

  /// Șterge din Google Calendar tot ce a pus aplicația (la oprire sau schimbare de calendar).
  static Future<void> removeAll() async {
    final now = DateTime.now();
    for (final e in await Db.range(now.subtract(const Duration(days: 400)),
        now.add(const Duration(days: 800)))) {
      if (e.extId == null) continue;
      await delete(e.extId);
      await Db.setExtId('events', e.id!, null);
    }
    for (final r in await Db.rules()) {
      if (r.extId == null) continue;
      await delete(r.extId);
      await Db.setExtId('rules', r.id!, null);
    }
  }
}
