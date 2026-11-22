import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Receipt rows store paths relative to the app documents directory
/// (`receipts/<id>.jpg`, `receipts/thumbnails/thumb_<id>.jpg`) from schema v8
/// on, so they survive restore on another install or device. Older rows held
/// absolute paths; [resolve] still accepts them.
class ReceiptPaths {
  const ReceiptPaths._();

  static const String folder = 'receipts';

  /// Overrides the documents directory (tests only).
  static String? debugDocumentsDir;

  static Future<String> _documentsDir() async =>
      debugDocumentsDir ?? (await getApplicationDocumentsDirectory()).path;

  /// The value to store for a receipt file: the part from `receipts/` onward,
  /// with `/` separators. A path without a `receipts` segment keeps only its
  /// file name, placed under `receipts/` (where restore puts receipt files).
  /// An already relative value is returned normalised.
  static String toStored(String path) {
    final normalised = path.replaceAll('\\', '/');
    final segments = normalised.split('/');
    final index = segments.lastIndexOf(folder);
    if (index >= 0 && index < segments.length - 1) {
      return segments.sublist(index).join('/');
    }
    return '$folder/${segments.last}';
  }

  /// Absolute path of a stored receipt value. A legacy absolute path that
  /// still exists is returned as is. Otherwise the relative part is joined
  /// onto the current documents directory.
  static Future<String> resolve(String stored) async {
    if (p.isAbsolute(stored) && await File(stored).exists()) return stored;
    final relative = toStored(stored);
    return p.joinAll([await _documentsDir(), ...relative.split('/')]);
  }
}
