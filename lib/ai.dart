import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini.dart';
import 'l10n.dart';
import 'net.dart';

/// Furnizorii AI suportați. Utilizatorul își pune propria cheie (BYOK).
class AiProvider {
  final String id;
  final String name;
  final String defaultModel;
  final String keyHelp;
  final bool needsKey;
  final bool needsBaseUrl;
  const AiProvider(this.id, this.name, this.defaultModel, this.keyHelp,
      {this.needsKey = true, this.needsBaseUrl = false});

  static const gemini = AiProvider('gemini', 'Google Gemini',
      Gemini.defaultModel, 'aistudio.google.com → Get API key');
  static const openai = AiProvider(
      'openai', 'OpenAI (ChatGPT)', 'gpt-4.1-mini', 'platform.openai.com → API keys');
  static const anthropic = AiProvider('anthropic', 'Anthropic (Claude)',
      'claude-haiku-5-5', 'console.anthropic.com → API keys');
  static const ollama = AiProvider('ollama', 'Ollama (local)', 'gemma3',
      'http://IP-ul-calculatorului:11434',
      needsKey: false, needsBaseUrl: true);

  static const all = [gemini, openai, anthropic, ollama];

  static AiProvider byId(String? id) =>
      all.firstWhere((x) => x.id == id, orElse: () => gemini);
}

/// Setările AI ale utilizatorului. Cheia stă criptat pe telefon
/// (Android Keystore), niciodată pe vreun server al aplicației.
class AiConfig {
  final AiProvider provider;
  final String key;
  final String model;
  final String baseUrl;
  AiConfig(this.provider, this.key, this.model, this.baseUrl);

  bool get ready =>
      (!provider.needsKey || key.isNotEmpty) &&
      (!provider.needsBaseUrl || baseUrl.isNotEmpty);

  static const _secure = FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true));

  static Future<AiConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    // Migrare: cheia Gemini stătea în preferințe necriptate.
    final old = prefs.getString('gemini_key');
    if (old != null && old.isNotEmpty) {
      try {
        await _secure.write(key: 'ai_key_gemini', value: old);
        await prefs.remove('gemini_key');
      } catch (_) {}
    }
    final prov = AiProvider.byId(prefs.getString('ai_provider'));
    String key = '';
    try {
      key = await _secure.read(key: 'ai_key_${prov.id}') ?? '';
    } catch (_) {}
    final model = prefs.getString('ai_model_${prov.id}') ??
        (prov.id == 'gemini' ? prefs.getString('gemini_model') : null) ??
        prov.defaultModel;
    final base = prefs.getString('ai_base_${prov.id}') ?? '';
    return AiConfig(prov, key, model, base);
  }

  /// Valorile salvate pentru un anumit furnizor (la schimbarea în Setări).
  static Future<AiConfig> loadFor(AiProvider prov) async {
    final prefs = await SharedPreferences.getInstance();
    String key = '';
    try {
      key = await _secure.read(key: 'ai_key_${prov.id}') ?? '';
    } catch (_) {}
    return AiConfig(
        prov,
        key,
        prefs.getString('ai_model_${prov.id}') ?? prov.defaultModel,
        prefs.getString('ai_base_${prov.id}') ?? '');
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ai_provider', provider.id);
    await prefs.setString('ai_model_${provider.id}',
        model.trim().isEmpty ? provider.defaultModel : model.trim());
    await prefs.setString('ai_base_${provider.id}', baseUrl.trim());
    await _secure.write(key: 'ai_key_${provider.id}', value: key.trim());
  }

  /// Șterge toate cheile salvate (la „Șterge toate datele”).
  static Future<void> wipeKeys() async {
    try {
      await _secure.deleteAll();
    } catch (_) {}
  }
}

/// Ce are voie asistentul AI să facă. Citirea e mereu permisă.
class AiPermissions {
  final bool add;
  final bool edit;
  final bool delete;

  /// Cere confirmare înainte de ștergeri sau de mai mult de 3 modificări odată.
  final bool confirm;
  const AiPermissions(
      {this.add = true, this.edit = true, this.delete = false, this.confirm = true});

  static Future<AiPermissions> load() async {
    final p = await SharedPreferences.getInstance();
    return AiPermissions(
      add: p.getBool('ai_perm_add') ?? true,
      edit: p.getBool('ai_perm_edit') ?? true,
      delete: p.getBool('ai_perm_delete') ?? false,
      confirm: p.getBool('ai_perm_confirm') ?? true,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('ai_perm_add', add);
    await p.setBool('ai_perm_edit', edit);
    await p.setBool('ai_perm_delete', delete);
    await p.setBool('ai_perm_confirm', confirm);
  }
}

/// O tură din conversație (pentru istoric).
typedef AiTurn = ({bool user, String text});

/// Cereri către OpenAI, Anthropic și Ollama. Gemini are clientul lui (gemini.dart).
class Ai {
  static String _mime(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.webp':
        return 'image/webp';
      default:
        return 'image/jpeg';
    }
  }

  /// Scoate obiectul JSON dintr-un răspuns (fără ``` sau text în jur).
  static String extractJson(String raw) {
    var t = raw.trim();
    if (t.startsWith('```')) {
      t = t.replaceAll(RegExp(r'^```(json)?|```$'), '').trim();
    }
    final a = t.indexOf('{');
    final b = t.lastIndexOf('}');
    if (a >= 0 && b > a) return t.substring(a, b + 1);
    return t;
  }

  /// Trimite o cerere și întoarce textul răspunsului.
  static Future<String> complete(
    AiConfig cfg, {
    required String system,
    List<AiTurn> history = const [],
    required String text,
    List<String> images = const [],
    bool json = true,
  }) async {
    switch (cfg.provider.id) {
      case 'gemini':
        return Gemini.complete(cfg.key, cfg.model,
            system: system, history: history, text: text, images: images, json: json);
      case 'anthropic':
        return _anthropic(cfg, system, history, text, images);
      default:
        return _openAiCompatible(cfg, system, history, text, images, json);
    }
  }

  static Future<String> test(AiConfig cfg) async {
    final r = await complete(cfg,
        system: 'Reply with the single word OK.', text: 'OK?', json: false);
    if (r.trim().isEmpty) throw Exception(tr('Răspuns gol', 'Empty reply'));
    return r.trim();
  }

  static Future<http.Response> _post(Uri url, Map<String, String> headers,
      Map<String, dynamic> body, bool hasImage) async {
    try {
      return await Net.client
          .post(url, headers: headers, body: jsonEncode(body))
          .timeout(Duration(seconds: hasImage ? 180 : 120));
    } on TimeoutException {
      Net.reset();
      throw Exception(tr('Serverul AI nu a răspuns la timp. Încearcă din nou.',
          'The AI server did not respond in time. Try again.'));
    } on SocketException catch (e) {
      Net.reset();
      throw Exception(tr('Problemă de conexiune: $e', 'Connection problem: $e'));
    }
  }

  static String _err(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final e = j['error'];
      final m = e is Map ? e['message'] : e;
      if (m != null) return 'HTTP ${r.statusCode}: $m';
    } catch (_) {}
    return 'HTTP ${r.statusCode}';
  }

  static Future<String> _openAiCompatible(AiConfig cfg, String system,
      List<AiTurn> history, String text, List<String> images, bool json) async {
    final isOllama = cfg.provider.id == 'ollama';
    var base = isOllama ? cfg.baseUrl.trim() : 'https://api.openai.com';
    if (base.endsWith('/')) base = base.substring(0, base.length - 1);
    if (!base.startsWith('http')) base = 'http://$base';
    final url = Uri.parse(base.endsWith('/v1')
        ? '$base/chat/completions'
        : '$base/v1/chat/completions');

    final content = <Map<String, dynamic>>[
      {'type': 'text', 'text': text},
      for (final img in images)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${_mime(img)};base64,${base64Encode(await File(img).readAsBytes())}'
          }
        },
    ];
    final messages = [
      {'role': 'system', 'content': system},
      for (final h in history)
        {'role': h.user ? 'user' : 'assistant', 'content': h.text.isEmpty ? '…' : h.text},
      {'role': 'user', 'content': images.isEmpty ? text : content},
    ];
    final r = await _post(
        url,
        {
          'Content-Type': 'application/json',
          if (cfg.key.isNotEmpty) 'Authorization': 'Bearer ${cfg.key.trim()}',
        },
        {
          'model': cfg.model.trim(),
          'messages': messages,
          'temperature': 0.2,
          if (json && !isOllama) 'response_format': {'type': 'json_object'},
          if (json && isOllama) 'format': 'json',
          'stream': false,
        },
        images.isNotEmpty);
    if (r.statusCode != 200) throw Exception(_err(r));
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final choices = j['choices'] as List? ?? [];
    if (choices.isEmpty) throw Exception(tr('Răspuns gol', 'Empty reply'));
    return (choices.first['message']?['content'] ?? '').toString();
  }

  static Future<String> _anthropic(AiConfig cfg, String system,
      List<AiTurn> history, String text, List<String> images) async {
    final messages = <Map<String, dynamic>>[];
    for (final h in history) {
      final role = h.user ? 'user' : 'assistant';
      if (messages.isEmpty && role != 'user') continue;
      if (messages.isNotEmpty && messages.last['role'] == role) continue;
      messages.add({'role': role, 'content': h.text.isEmpty ? '…' : h.text});
    }
    if (messages.isNotEmpty && messages.last['role'] == 'user') {
      messages.add({'role': 'assistant', 'content': '…'});
    }
    messages.add({
      'role': 'user',
      'content': [
        for (final img in images)
          {
            'type': 'image',
            'source': {
              'type': 'base64',
              'media_type': _mime(img),
              'data': base64Encode(await File(img).readAsBytes()),
            }
          },
        {'type': 'text', 'text': text},
      ],
    });
    final r = await _post(
        Uri.parse('https://api.anthropic.com/v1/messages'),
        {
          'Content-Type': 'application/json',
          'x-api-key': cfg.key.trim(),
          'anthropic-version': '2023-06-01',
        },
        {
          'model': cfg.model.trim(),
          'max_tokens': 4096,
          'temperature': 0.2,
          'system': system,
          'messages': messages,
        },
        images.isNotEmpty);
    if (r.statusCode != 200) throw Exception(_err(r));
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    return [
      for (final c in (j['content'] as List? ?? []))
        if (c is Map && c['type'] == 'text') c['text']
    ].join();
  }
}
