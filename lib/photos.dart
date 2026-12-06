import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'l10n.dart';

class Photos {
  static final _picker = ImagePicker();

  /// Copiază poza în folderul aplicației, ca să nu dispară din cache.
  static Future<String> _save(XFile x) async {
    final dir = Directory(
        p.join((await getApplicationDocumentsDirectory()).path, 'poze'));
    await dir.create(recursive: true);
    final ext = p.extension(x.path).isEmpty ? '.jpg' : p.extension(x.path);
    final dest =
        p.join(dir.path, '${DateTime.now().microsecondsSinceEpoch}$ext');
    await File(x.path).copy(dest);
    return dest;
  }

  static Future<List<String>> pick(BuildContext context) async {
    final src = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(tr('Din galerie', 'From gallery')),
            onTap: () => Navigator.pop(c, 'g'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(tr('Fă o poză', 'Take a photo')),
            onTap: () => Navigator.pop(c, 'c'),
          ),
        ]),
      ),
    );
    if (src == null) return [];
    if (src == 'g') {
      final xs = await _picker.pickMultiImage(maxWidth: 1600, imageQuality: 85);
      return [for (final x in xs) await _save(x)];
    }
    final x = await _picker.pickImage(
        source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
    return x == null ? [] : [await _save(x)];
  }
}

class PhotoThumb extends StatelessWidget {
  final String path;
  final double size;
  final VoidCallback? onRemove;
  const PhotoThumb(this.path, {super.key, this.size = 72, this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PhotoViewer(path)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.file(File(path),
              width: size,
              height: size,
              cacheWidth: (size * MediaQuery.of(context).devicePixelRatio).round(),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                  width: size,
                  height: size,
                  color: Colors.black12,
                  child: const Icon(Icons.broken_image))),
        ),
      ),
      if (onRemove != null)
        Positioned(
          right: 2,
          top: 2,
          child: GestureDetector(
            onTap: onRemove,
            child: const CircleAvatar(
              radius: 11,
              backgroundColor: Colors.black54,
              child: Icon(Icons.close, size: 14, color: Colors.white),
            ),
          ),
        ),
    ]);
  }
}

class PhotoViewer extends StatelessWidget {
  final String path;
  const PhotoViewer(this.path, {super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: Center(
          child: InteractiveViewer(maxScale: 5, child: Image.file(File(path))),
        ),
      );
}
