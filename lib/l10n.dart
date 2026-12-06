import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Limba aplicației (română / engleză).
///
/// Textele sunt scrise direct în cod, în ambele limbi: `tr('Salvează', 'Save')`.
/// Așa nu e nevoie de generare de cod și fiecare text are traducerea lângă el.
class L {
  /// 'system', 'ro' sau 'en'.
  static String setting = 'system';
  static bool en = false;

  /// Se schimbă când utilizatorul schimbă limba (aplicația se redesenează).
  static final changed = ValueNotifier<int>(0);

  /// Codul de limbă pentru formatarea datelor (intl).
  static String get loc => en ? 'en' : 'ro';

  static bool _resolve(String s) {
    if (s == 'en') return true;
    if (s == 'ro') return false;
    final code = ui.PlatformDispatcher.instance.locale.languageCode;
    return code != 'ro';
  }

  static Future<void> load() async {
    await initializeDateFormatting('ro');
    await initializeDateFormatting('en');
    final p = await SharedPreferences.getInstance();
    setting = p.getString('app_lang') ?? 'system';
    en = _resolve(setting);
    // Widgetul nativ citește limba din preferințe.
    await p.setString('app_lang_resolved', loc);
  }

  static Future<void> set(String s) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('app_lang', s);
    setting = s;
    en = _resolve(s);
    await p.setString('app_lang_resolved', loc);
    changed.value++;
  }
}

/// Textul în limba curentă.
String tr(String ro, String en) => L.en ? en : ro;
