import 'dart:io';

import '../../src/rust/api/backup.dart' as rust_api;
import '../../src/rust/frb_generated.dart';

/// Result from the native archive engine. A `null` result means that the
/// native library could not be initialized and the caller should use Dart.
class RustArchiveValidationResult {
  final bool isValid;
  final String message;
  final String? errorCode;

  const RustArchiveValidationResult({
    required this.isValid,
    required this.message,
    this.errorCode,
  });
}

/// Thin adapter around generated flutter_rust_bridge bindings.
class RustBackupArchiveProcessor {
  static Future<bool>? _initialization;

  bool get isInitialized => _initialization != null;

  Future<bool> _initialize() async {
    try {
      await RustLib.init();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<RustArchiveValidationResult?> validateAndExtract({
    required File archive,
    required Directory destination,
    required bool includeReceipts,
  }) async {
    final available = await (_initialization ??= _initialize());
    if (!available) return null;

    try {
      final result = await rust_api.validateAndExtractBackup(
        archivePath: archive.path,
        destinationPath: destination.path,
        includeReceipts: includeReceipts,
      );
      return RustArchiveValidationResult(
        isValid: result.isValid,
        message: result.message,
        errorCode: result.errorCode?.name,
      );
    } catch (_) {
      return const RustArchiveValidationResult(
        isValid: false,
        errorCode: 'unexpectedPanic',
        message: 'The backup could not be safely processed.',
      );
    }
  }
}
