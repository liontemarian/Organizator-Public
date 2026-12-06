import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'schedule_parser.dart';

/// Recunoaștere de text pe telefon (Google ML Kit), fără internet și fără AI.
class Ocr {
  /// Textul complet și rândurile cu poziția lor.
  static Future<(String, List<OcrLine>)> read(String path) async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final r = await rec.processImage(InputImage.fromFilePath(path));
      final lines = <OcrLine>[];
      for (final b in r.blocks) {
        for (final l in b.lines) {
          final bb = l.boundingBox;
          lines.add(OcrLine(l.text, bb.left, bb.top, bb.right, bb.bottom));
        }
      }
      return (r.text, lines);
    } finally {
      await rec.close();
    }
  }
}
