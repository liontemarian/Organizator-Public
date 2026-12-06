import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tema (sistem / luminoasă / întunecată) și acordul pentru termeni.
class AppSettings {
  static final theme = ValueNotifier<ThemeMode>(ThemeMode.system);

  /// true după ce utilizatorul a acceptat termenii (atunci apare aplicația).
  static final accepted = ValueNotifier<bool>(false);

  /// Versiunea termenilor acceptați. Crește dacă se schimbă documentele.
  static const termsVersion = 1;

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    theme.value = ThemeMode.values[(p.getInt('theme_mode') ?? 0).clamp(0, 2)];
    accepted.value = (p.getInt('terms_accepted') ?? 0) >= termsVersion;
  }

  static Future<void> setTheme(ThemeMode m) async {
    theme.value = m;
    (await SharedPreferences.getInstance()).setInt('theme_mode', m.index);
  }

  static Future<bool> acceptedTerms() async =>
      ((await SharedPreferences.getInstance()).getInt('terms_accepted') ?? 0) >=
      termsVersion;

  static Future<void> acceptTerms() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('terms_accepted', termsVersion);
    await p.setString('terms_accepted_at', DateTime.now().toIso8601String());
    accepted.value = true;
  }

  /// Orele în care utilizatorul e de obicei treaz (pentru „timp liber”).
  static Future<(int, int)> awake() async {
    final p = await SharedPreferences.getInstance();
    return (p.getInt('awake_from') ?? 7 * 60, p.getInt('awake_to') ?? 23 * 60);
  }

  static Future<void> setAwake(int from, int to) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('awake_from', from);
    await p.setInt('awake_to', to);
  }
}
