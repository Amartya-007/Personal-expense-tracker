import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/receipt_paths.dart';
import '../../data/models/receipt_model.dart';

/// JPEG thumbnail bytes, or null if [bytes] is not a readable image.
/// Top-level so it can run in an isolate.
Uint8List? _makeThumbnail(Uint8List bytes) {
  final original = img.decodeImage(bytes);
  if (original == null) return null;
  return img.encodeJpg(img.copyResize(original, width: 250), quality: 75);
}

class ReceiptStorageService {
  final ImagePicker _picker = ImagePicker();
  final Uuid _uuid = const Uuid();

  Future<ReceiptModel?> captureAndSaveReceipt(ImageSource source, String transactionId) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1920,
        maxHeight: 1920,
      );

      if (file == null) return null;

      final docsDir = await getApplicationDocumentsDirectory();
      final receiptsDir = Directory(p.join(docsDir.path, 'receipts'));
      final thumbsDir = Directory(p.join(docsDir.path, 'receipts', 'thumbnails'));

      if (!await receiptsDir.exists()) await receiptsDir.create(recursive: true);
      if (!await thumbsDir.exists()) await thumbsDir.create(recursive: true);

      final receiptId = _uuid.v4();
      final ext = p.extension(file.path).isNotEmpty ? p.extension(file.path) : '.jpg';

      final targetPath = p.join(receiptsDir.path, '$receiptId$ext');
      final thumbPath = p.join(thumbsDir.path, 'thumb_$receiptId$ext');

      // Save main image
      await File(file.path).copy(targetPath);
      final bytes = await File(targetPath).readAsBytes();

      // Decode, resize and encode in a background isolate so the UI stays smooth.
      final thumbBytes = await Isolate.run(() => _makeThumbnail(bytes));
      if (thumbBytes != null) {
        await File(thumbPath).writeAsBytes(thumbBytes);
      } else {
        await File(targetPath).copy(thumbPath);
      }

      // Stored relative to the documents folder so a restore on another
      // install still finds the files (see ReceiptPaths).
      final receipt = ReceiptModel(
        id: receiptId,
        transactionId: transactionId,
        filePath: ReceiptPaths.toStored(targetPath),
        thumbnailPath: ReceiptPaths.toStored(thumbPath),
        createdAt: DateTime.now(),
      );

      await AppLogger.info('Receipt image saved', category: LogCategory.transactions);
      return receipt;
    } catch (e, stack) {
      await AppLogger.error('Failed to capture receipt', error: e, stackTrace: stack, category: LogCategory.transactions);
      return null;
    }
  }
}
