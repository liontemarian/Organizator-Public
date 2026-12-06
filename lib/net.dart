import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cronet_http/cronet_http.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Client HTTP comun. Pe Android folosește Cronet (rețeaua din Chrome), care
/// se descurcă mult mai bine cu schimbări Wi-Fi/5G, IPv6 și conexiuni instabile.
///
/// Dacă DNS-ul telefonului nu găsește serverul (eroare „NAME_NOT_RESOLVED”),
/// trecem pe un client care află adresa prin DNS-over-HTTPS (Google / Cloudflare,
/// accesate direct prin IP) și se conectează direct, cu verificare TLS normală.
class Net {
  static http.Client? _c;

  /// Activat automat după o eroare de DNS; rămâne activ cât rulează aplicația.
  static bool useDoh = false;

  static final _dnsCache = <String, (String, DateTime)>{};

  static http.Client get client {
    final c = _c;
    if (c != null) return c;
    if (useDoh) return _c = _dohClient();
    if (Platform.isAndroid) {
      try {
        final engine = CronetEngine.build(
          cacheMode: CacheMode.memory,
          cacheMaxSize: 1024 * 1024,
          userAgent: 'Organizator',
        );
        return _c = CronetClient.fromCronetEngine(engine, closeEngine: true);
      } catch (_) {
        // Fără Cronet (ex. fără Google Play Services) → client Dart standard.
      }
    }
    return _c = IOClient(
        HttpClient()..connectionTimeout = const Duration(seconds: 15));
  }

  /// După o eroare de rețea pornim cu o conexiune nouă.
  static void reset() {
    try {
      _c?.close();
    } catch (_) {}
    _c = null;
  }

  static bool isDnsError(Object e) {
    final t = e.toString();
    return t.contains('NAME_NOT_RESOLVED') ||
        t.contains('host lookup') ||
        t.contains('No address associated');
  }

  /// Adresa IPv4 a unui host prin DNS-over-HTTPS (fără DNS-ul telefonului).
  static Future<String?> resolve(String host) async {
    final hit = _dnsCache[host];
    if (hit != null && hit.$2.isAfter(DateTime.now())) return hit.$1;
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      for (final url in [
        'https://8.8.8.8/resolve?name=$host&type=A',
        'https://1.1.1.1/dns-query?name=$host&type=A',
      ]) {
        try {
          final req = await hc.getUrl(Uri.parse(url));
          req.headers.set('accept', 'application/dns-json');
          final res = await req.close().timeout(const Duration(seconds: 8));
          final body = await res.transform(utf8.decoder).join();
          final j = jsonDecode(body);
          for (final a in (j['Answer'] as List? ?? [])) {
            if (a['type'] == 1) {
              final ip = a['data'].toString();
              final ttl = (a['TTL'] as num?)?.toInt() ?? 300;
              _dnsCache[host] =
                  (ip, DateTime.now().add(Duration(seconds: ttl.clamp(60, 3600))));
              return ip;
            }
          }
        } catch (_) {
          continue;
        }
      }
      return null;
    } finally {
      hc.close();
    }
  }

  static http.Client _dohClient() {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    hc.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
      Future<Socket> open() async {
        final ip = await resolve(uri.host);
        if (ip == null) {
          throw SocketException('Nu am putut afla adresa pentru ${uri.host}');
        }
        final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
        final s = await Socket.connect(ip, port,
            timeout: const Duration(seconds: 15));
        if (uri.scheme != 'https') return s;
        // TLS cu numele real al serverului (SNI + verificarea certificatului).
        return SecureSocket.secure(s, host: uri.host);
      }

      return ConnectionTask.fromSocket(open(), () {});
    };
    return IOClient(hc);
  }
}
