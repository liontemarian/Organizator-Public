import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'models.dart';

class Notif {
  static final _p = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _p.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  /// [askPermission] = false în fundal (acolo nu se pot afișa dialoguri).
  static Future<void> init({bool askPermission = true}) async {
    if (!_ready) {
      tzdata.initializeTimeZones();
      // Programările folosesc momente absolute, deci zona contează doar formal.
      tz.setLocalLocation(tz.getLocation('Europe/Bucharest'));
      await _p.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ));
      _ready = true;
    }
    if (askPermission) await _android?.requestNotificationsPermission();
  }

  static Future<bool> canExact() async =>
      await _android?.canScheduleExactNotifications() ?? false;

  static Future<void> requestExact() async {
    await _android?.requestExactAlarmsPermission();
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'prioritare',
      'Evenimente prioritare',
      channelDescription: 'Remindere pentru evenimentele cu prioritate',
      importance: Importance.max,
      priority: Priority.high,
    ),
  );

  static const _emailDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'email',
      'Evenimente din email',
      channelDescription: 'Când asistentul adaugă evenimente găsite în email',
      importance: Importance.defaultImportance,
    ),
  );

  /// Fiecare eveniment folosește două ID-uri: id*2 (reminder) și id*2+1 (la start).
  static Future<void> schedule(Event e) async {
    if (e.id == null) return;
    await cancel(e.id!);
    if (!e.priority) return;

    final now = DateTime.now();
    final mode = await canExact()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    final jobs = <int, (DateTime, String)>{
      e.id! * 2 + 1: (e.start, 'Începe acum (${e.timeLabel})'),
    };
    if (e.reminderMinutes > 0) {
      jobs[e.id! * 2] = (
        e.start.subtract(Duration(minutes: e.reminderMinutes)),
        '${reminderOptions[e.reminderMinutes] ?? '${e.reminderMinutes} min înainte'} · ${dayLabel(e.start)}, ${e.timeLabel}',
      );
    }

    for (final j in jobs.entries) {
      final (at, body) = j.value;
      if (!at.isAfter(now)) continue;
      await _p.zonedSchedule(
        j.key,
        '⭐ ${e.title}',
        body,
        tz.TZDateTime.from(at, tz.local),
        _details,
        androidScheduleMode: mode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  static Future<void> cancel(int id) async {
    await _p.cancel(id * 2);
    await _p.cancel(id * 2 + 1);
  }

  /// Rezumat după o verificare de email (ID fix, se suprascrie).
  static Future<void> emailSummary(List<Event> added) async {
    if (added.isEmpty) return;
    final lines = added
        .take(5)
        .map((e) => '${dayLabel(e.start)} ${hm(e.start)} · ${e.title}')
        .join('\n');
    await _p.show(
      1999999999,
      '✉️ ${added.length} ${added.length == 1 ? 'eveniment nou' : 'evenimente noi'} din email',
      lines,
      _emailDetails,
    );
  }

  /// Programează o notificare la un moment fix (folosit de rezumat și reguli).
  static Future<void> at(int id, String title, String body, DateTime when,
      {bool summary = false}) async {
    if (!when.isAfter(DateTime.now())) return;
    final mode = await canExact()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
    await _p.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(when, tz.local),
      summary
          ? NotificationDetails(
              android: AndroidNotificationDetails(
                'rezumat',
                'Rezumatul zilei',
                channelDescription: 'Programul zilei, dimineața',
                styleInformation: BigTextStyleInformation(body),
              ),
            )
          : _details,
      androidScheduleMode: mode,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }

  static Future<void> cancelId(int id) => _p.cancel(id);

  // ID-uri rezervate: reguli 1.000.000.000+, rezumat 1.900.000.000+.
  static const ruleBase = 1000000000;
  static const summaryBase = 1900000000;

  /// Notificări pentru aparițiile regulilor prioritare din următoarele 14 zile.
  static Future<void> scheduleRules(List<Event> occurrences) async {
    final pending = await _p.pendingNotificationRequests();
    for (final n in pending) {
      if (n.id >= ruleBase && n.id < summaryBase) await _p.cancel(n.id);
    }
    var i = 0;
    for (final e in occurrences) {
      if (!e.priority || e.ruleId == null) continue;
      final when = e.start.subtract(Duration(minutes: e.reminderMinutes));
      await at(ruleBase + (i++), '⭐ ${e.title}',
          '${dayLabel(e.start)}, ${e.timeLabel}', when);
      if (i > 500) break;
    }
  }

}
