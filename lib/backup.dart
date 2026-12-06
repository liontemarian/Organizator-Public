import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'db.dart';
import 'hooks.dart';

/// Backup complet (evenimente, reguli, notițe + poze) într-un fișier .zip
/// salvat unde alegi tu (inclusiv Google Drive), și restaurare din el.
class Backup {
  static const _ch = MethodChannel('organizator/native');

  static Future<String> _photosDir() async =>
      p.join((await getApplicationDocumentsDirectory()).path, 'poze');

  /// true = salvat, false = anulat de utilizator.
  static Future<bool> export() async {
    final dbPath = await Db.path();
    await Db.close(); // scrie tot pe disc înainte de copiere
    final name =
        'organizator-backup-${DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now())}.zip';
    final ok = await _ch.invokeMethod<bool>('backupExport', {
      'db': dbPath,
      'photos': await _photosDir(),
      'name': name,
    });
    return ok ?? false;
  }

  /// Înlocuiește datele actuale cu cele din backup. true = restaurat.
  static Future<bool> import() async {
    final dbPath = await Db.path();
    await Db.close();
    final ok = await _ch.invokeMethod<bool>('backupImport', {
      'db': dbPath,
      'photos': await _photosDir(),
    });
    Db.changed.value++;
    if (ok == true) await Hooks.refresh();
    return ok ?? false;
  }
}
