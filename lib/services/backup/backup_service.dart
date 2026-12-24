import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/constants/app_constants.dart';
import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import 'rust_backup_archive_processor.dart';

/// A backup file that cannot be used. [message] is safe to show to the user.
class BackupException implements Exception {
  final String message;
  const BackupException(this.message);

  @override
  String toString() => message;
}

class BackupService {
  BackupService({
    RustBackupArchiveProcessor? rustArchiveProcessor,
    this._useRustArchiveEngine = true,
  }) : _rustArchiveProcessor =
           rustArchiveProcessor ?? RustBackupArchiveProcessor();

  final RustBackupArchiveProcessor _rustArchiveProcessor;
  final bool _useRustArchiveEngine;

  /// Newest safety backups kept after a new one is made.
  static const int safetyBackupsToKeep = 3;

  /// Why the last call to [restoreFullBackupPackage] returned `false`, in words
  /// for the user. `null` after a successful restore.
  String? lastRestoreError;

  Future<Directory> _getDocsDirectory() async {
    try {
      return await getApplicationDocumentsDirectory();
    } catch (_) {
      return Directory.systemTemp;
    }
  }

  /// Computes SHA-256 hash of a file for integrity verification in a background isolate,
  /// streaming it so a large database is never held in memory.
  Future<String> _computeFileSha256(File file) async {
    final filePath = file.path;
    return await Isolate.run(() async {
      final f = File(filePath);
      return (await sha256.bind(f.openRead()).first).toString();
    });
  }

  /// Creates a complete restorable snapshot archive containing SQLite database,
  /// receipt files, and manifest metadata.
  Future<File> createFullBackupPackage() async {
    AppLogger.info('Backup started', category: LogCategory.backup);
    Directory? zipPrepDir;
    File? zipFile;
    try {
      final docsDir = await _getDocsDirectory();
      final receiptsDir = Directory(p.join(docsDir.path, 'receipts'));

      final db = await DatabaseHelper.instance.database;
      try {
        await db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}

      zipPrepDir = Directory(
        p.join(
          docsDir.path,
          'zip_prep_${DateTime.now().millisecondsSinceEpoch}',
        ),
      );
      if (await zipPrepDir.exists()) await zipPrepDir.delete(recursive: true);
      await zipPrepDir.create(recursive: true);

      // Use SQLite VACUUM INTO to safely export active DB (supports both file and in-memory databases)
      final stagedDb = File(p.join(zipPrepDir.path, AppConstants.dbFileName));
      await db.execute('VACUUM INTO ?', [stagedDb.path]);

      if (!await stagedDb.exists()) {
        throw Exception(
          'Failed to generate backup database snapshot via VACUUM INTO',
        );
      }

      final dbChecksum = await _computeFileSha256(stagedDb);

      // Collect table row counts for manifest
      final txCount =
          Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM transactions'),
          ) ??
          0;
      final accCount =
          Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM accounts'),
          ) ??
          0;
      final catCount =
          Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM categories'),
          ) ??
          0;
      final dbVersion = Sqflite.firstIntValue(
        await db.rawQuery('PRAGMA user_version'),
      );

      final receiptFiles = <File>[
        if (await receiptsDir.exists())
          ...await receiptsDir
              .list(recursive: true)
              .where((e) => e is File)
              .cast<File>()
              .toList(),
      ];

      final manifest = {
        'version': AppConstants.backupVersion,
        'dbVersion': dbVersion,
        'createdAt': DateTime.now().toIso8601String(),
        'appName': AppConstants.appName,
        'dbChecksum': dbChecksum,
        'counts': {
          'transactions': txCount,
          'accounts': accCount,
          'categories': catCount,
        },
        'receiptCount': receiptFiles.length,
      };

      final backupFileName =
          'MyKhata_Backup_${DateTime.now().millisecondsSinceEpoch}.zip';
      zipFile = File(p.join(docsDir.path, backupFileName));

      // Files are streamed from disk into the zip one at a time.
      final encoder = ZipFileEncoder()..create(zipFile.path);
      try {
        encoder.addArchiveFile(
          ArchiveFile.string(
            AppConstants.backupManifestFileName,
            jsonEncode(manifest),
          ),
        );
        await encoder.addFile(stagedDb, AppConstants.dbFileName);
        for (final receipt in receiptFiles) {
          final rel = p.relative(receipt.path, from: receiptsDir.path);
          await encoder.addFile(receipt, 'receipts/$rel');
        }
      } finally {
        await encoder.close();
      }

      await AppLogger.info(
        'Backup archive created',
        category: LogCategory.backup,
        details: '${receiptFiles.length} receipts included',
      );
      return zipFile;
    } catch (e, stack) {
      try {
        if (zipFile != null && await zipFile.exists()) await zipFile.delete();
      } catch (_) {}
      await AppLogger.error(
        'Backup creation failed',
        error: e,
        stackTrace: stack,
        category: LogCategory.backup,
      );
      rethrow;
    } finally {
      try {
        if (zipPrepDir != null && await zipPrepDir.exists()) {
          await zipPrepDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  /// Reduces an archive entry name to the name restore will use, or `null`
  /// when restore ignores the entry. Throws [BackupException] for names that
  /// could write outside the target folder (absolute paths, `..`).
  static String? _safeEntryName(String raw) {
    final name = raw.replaceAll('\\', '/');
    final segments = name.split('/');
    if (name.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(name) ||
        segments.contains('..')) {
      throw const BackupException(
        'The backup contains an unsafe file path and was not restored.',
      );
    }
    final normalized = p.posix.normalize(name);
    if (normalized == AppConstants.backupManifestFileName ||
        normalized == AppConstants.dbFileName) {
      return normalized;
    }
    if (normalized.startsWith('receipts/') && normalized.length > 9) {
      return normalized;
    }
    return null;
  }

  /// Streams the entries restore needs from [zipFile] into [destDir]. The
  /// manifest and database are mandatory; receipts only when
  /// [includeReceipts]. Anything else in the archive is ignored.
  Future<void> _extractArchive(
    File zipFile,
    Directory destDir, {
    required bool includeReceipts,
  }) async {
    final input = InputFileStream(zipFile.path);
    try {
      final Archive archive;
      try {
        archive = ZipDecoder().decodeStream(input);
      } catch (_) {
        throw const BackupException(
          'The file is not a valid MyKhata backup (it may be damaged).',
        );
      }
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final name = _safeEntryName(entry.name);
        if (name == null) continue;
        if (!includeReceipts && name.startsWith('receipts/')) continue;

        final target = p.join(destDir.path, name);
        if (!p.isWithin(destDir.path, target)) {
          throw const BackupException(
            'The backup contains an unsafe file path and was not restored.',
          );
        }
        await Directory(p.dirname(target)).create(recursive: true);
        final out = OutputFileStream(target);
        try {
          entry.writeContent(out);
        } finally {
          await out.close();
        }
      }
    } finally {
      await input.close();
    }
    if (!await File(p.join(destDir.path, AppConstants.backupManifestFileName))
            .exists() ||
        !await File(p.join(destDir.path, AppConstants.dbFileName)).exists()) {
      throw const BackupException(
        'The backup is missing its manifest or database.',
      );
    }
  }

  /// Uses Rust for archive work when its native library is available. The
  /// existing Dart implementation remains the fallback for unsupported builds.
  Future<void> _extractAndValidateArchive(
    File zipFile,
    Directory destDir, {
    required bool includeReceipts,
  }) async {
    if (_useRustArchiveEngine) {
      final result = await _rustArchiveProcessor.validateAndExtract(
        archive: zipFile,
        destination: destDir,
        includeReceipts: includeReceipts,
      );
      if (result != null) {
        if (!result.isValid) throw BackupException(result.message);
        return;
      }
    }

    await _extractArchive(zipFile, destDir, includeReceipts: includeReceipts);
    await _validateManifest(destDir);
  }

  /// Checks the manifest and that the extracted database matches the checksum
  /// it records. The checksum is mandatory: a backup without one cannot be
  /// proven intact.
  Future<void> _validateManifest(Directory dir) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(
        await File(p.join(dir.path, AppConstants.backupManifestFileName))
            .readAsString(),
      );
    } catch (_) {
      throw const BackupException('The backup manifest is unreadable.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const BackupException('The backup manifest is unreadable.');
    }
    final version = decoded['version'];
    if (version == null || version.toString().isEmpty) {
      throw const BackupException('The backup manifest has no version.');
    }
    if (decoded['appName'] != AppConstants.appName) {
      throw const BackupException('This is not a MyKhata backup.');
    }
    final expected = decoded['dbChecksum'];
    if (expected is! String || expected.isEmpty) {
      throw const BackupException(
        'The backup is incomplete or corrupted: it has no integrity checksum.',
      );
    }
    final actual = await _computeFileSha256(
      File(p.join(dir.path, AppConstants.dbFileName)),
    );
    if (actual != expected) {
      throw const BackupException(
        'The backup is incomplete or corrupted: its database failed the integrity check.',
      );
    }
  }

  /// Confirms a backup ZIP is complete and readable: it must contain the
  /// manifest and the database, and the database must match the checksum
  /// recorded in the manifest. Throws if anything is wrong.
  Future<void> verifyBackupArchive(File zipFile) async {
    if (!await zipFile.exists() || await zipFile.length() == 0) {
      throw const BackupException('The backup file is empty.');
    }
    final docsDir = await _getDocsDirectory();
    final dir = Directory(
      p.join(
        docsDir.path,
        'verify_temp_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await dir.create(recursive: true);
    try {
      await _extractAndValidateArchive(zipFile, dir, includeReceipts: false);
    } finally {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Creates a backup and lets the user save it somewhere they can find it
  /// (Downloads, Drive, an SD card...) through Android's system "save file"
  /// dialog (Storage Access Framework). No storage permission is needed.
  ///
  /// Returns where the file was saved, or `null` if the user cancelled the
  /// dialog. Throws if the backup could not be created, verified or saved.
  ///
  /// The ZIP is exactly what [createFullBackupPackage] produces, so
  /// [restoreFullBackupPackage] restores it unchanged.
  Future<String?> exportBackupForUser() async {
    final zipFile = await createFullBackupPackage();
    try {
      // Never hand the user a backup that cannot be restored.
      await verifyBackupArchive(zipFile);

      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save MyKhata backup',
        fileName: p.basename(zipFile.path),
        type: FileType.any,
        // The save dialog needs the bytes in memory; this is the one read.
        bytes: await zipFile.readAsBytes(),
      );

      if (savedUri == null) {
        await AppLogger.info(
          'Backup export cancelled by the user',
          category: LogCategory.backup,
        );
        return null;
      }
      await AppLogger.info(
        'Backup exported to a user-selected location',
        category: LogCategory.backup,
      );
      // file_picker 13 returns a Uri; keep a file-system path when the scheme
      // is `file`, otherwise hand back the Uri string (e.g. Android SAF
      // `content://` targets) for display.
      return savedUri.isScheme('file')
          ? savedUri.toFilePath()
          : savedUri.toString();
    } catch (e, stack) {
      await AppLogger.error(
        'Backup export failed',
        error: e,
        stackTrace: stack,
        category: LogCategory.backup,
      );
      rethrow;
    } finally {
      // The copy in app storage was only a staging file; the user now has
      // their own copy (or cancelled).
      try {
        if (await zipFile.exists()) await zipFile.delete();
      } catch (_) {}
    }
  }

  /// Creates a complete backup silently, in private app storage
  /// (`safety_backups/`), and verifies it. Used right before destructive
  /// operations. There is no dialog and no user step.
  ///
  /// Throws if the backup cannot be created or fails verification, so the
  /// caller can abort instead of proceeding without a safety net. Afterwards
  /// older safety backups are pruned by [pruneSafetyBackups], which always
  /// keeps the newest [safetyBackupsToKeep].
  Future<File> createSafetyBackup() async {
    final created = await createFullBackupPackage();
    File? target;
    try {
      final docsDir = await _getDocsDirectory();
      final dir = Directory(p.join(docsDir.path, 'safety_backups'));
      await dir.create(recursive: true);

      target = File(
        p.join(
          dir.path,
          'MyKhata_PreDelete_${DateTime.now().millisecondsSinceEpoch}.zip',
        ),
      );
      await created.copy(target.path);
      if (!await target.exists() || await target.length() == 0) {
        throw Exception('The safety backup could not be stored.');
      }
      // Verify the stored copy, not just the staging file.
      await verifyBackupArchive(target);

      await created.delete();
      await AppLogger.info(
        'Created safety backup before a destructive operation',
        category: LogCategory.backup,
      );

      try {
        await pruneSafetyBackups();
      } catch (e) {
        // The new backup is safe; a pruning problem must not fail the caller.
        await AppLogger.warning(
          'Could not prune old safety backups',
          category: LogCategory.backup,
          error: e,
        );
      }
      return target;
    } catch (_) {
      // Leave nothing half-made behind.
      for (final f in [created, target]) {
        try {
          if (f != null && await f.exists()) await f.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Deletes safety backups older than the newest [keep], but only when the
  /// newest one verifies, so the latest valid backup is never the one
  /// removed. A backup that fails verification is never deleted
  /// automatically. Returns the file names removed.
  Future<List<String>> pruneSafetyBackups({
    int keep = safetyBackupsToKeep,
  }) async {
    final docsDir = await _getDocsDirectory();
    final dir = Directory(p.join(docsDir.path, 'safety_backups'));
    if (!await dir.exists()) return const [];

    final zips = <(File, DateTime)>[];
    await for (final e in dir.list()) {
      if (e is File && e.path.toLowerCase().endsWith('.zip')) {
        zips.add((e, (await e.stat()).modified));
      }
    }
    if (zips.length <= keep) return const [];
    zips.sort((a, b) {
      final byTime = b.$2.compareTo(a.$2);
      return byTime != 0 ? byTime : b.$1.path.compareTo(a.$1.path);
    });

    try {
      await verifyBackupArchive(zips.first.$1);
    } catch (e) {
      await AppLogger.warning(
        'Safety backup pruning skipped: newest backup did not verify',
        category: LogCategory.backup,
        error: e,
      );
      return const [];
    }

    final removed = <String>[];
    for (final (file, _) in zips.skip(keep)) {
      try {
        await verifyBackupArchive(file);
      } catch (_) {
        continue; // unverifiable backups are left for the user to decide
      }
      await file.delete();
      removed.add(p.basename(file.path));
      await AppLogger.info(
        'Pruned old safety backup ${p.basename(file.path)}',
        category: LogCategory.backup,
      );
    }
    return removed;
  }

  /// A readable location for the path returned by [exportBackupForUser].
  /// Android returns a document path such as `/document/primary:Download/x.zip`.
  static String describeSavedLocation(String savedPath) {
    final match = RegExp(r'primary:(.+)$').firstMatch(savedPath);
    if (match != null) return 'Internal storage/${match.group(1)}';
    return savedPath;
  }

  /// Rejects a staged database that is from a newer app, or is not a MyKhata
  /// database at all. Older schema versions are accepted: reopening them runs
  /// the normal migration.
  Future<void> _checkStagedDatabase(File stagedDbFile) async {
    Database? testDb;
    try {
      testDb = await openDatabase(stagedDbFile.path, readOnly: true);
      final check = await testDb.rawQuery('PRAGMA quick_check');
      if (check.isEmpty || check.first.values.first != 'ok') {
        throw const BackupException(
          'The backup database failed its integrity check.',
        );
      }
      final version =
          Sqflite.firstIntValue(await testDb.rawQuery('PRAGMA user_version')) ??
          0;
      if (version > DatabaseHelper.schemaVersion) {
        throw const BackupException(
          'This backup was made by a newer version of MyKhata. Update the app to restore it. Your data was not changed.',
        );
      }
      final tables = (await testDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name IN ('transactions', 'accounts')",
      )).length;
      if (tables != 2) {
        throw const BackupException('This is not a MyKhata database.');
      }
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException(
        'The backup database could not be read (it may be damaged).',
      );
    } finally {
      if (testDb != null && testDb.isOpen) await testDb.close();
    }
  }

  /// Alert markers are keyed by budget id and period. After a restore they
  /// could match different budgets, so they are cleared.
  Future<void> _clearBudgetAlertMarkers() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().where(
        (k) => k.startsWith('budget_alert_'),
      )) {
        await prefs.remove(key);
      }
    } catch (e) {
      await AppLogger.warning(
        'Could not clear budget alert markers after restore',
        category: LogCategory.restore,
        error: e,
      );
    }
  }

  /// Replaces the database file at [activeDbPath] with [source], removing the
  /// old WAL/SHM sidecars so they cannot be replayed onto the new file.
  Future<void> _replaceDatabaseFile(String activeDbPath, File source) async {
    await DatabaseHelper.instance.close();
    try {
      await databaseFactory.deleteDatabase(activeDbPath);
    } catch (_) {}

    for (final sidecar in ['$activeDbPath-wal', '$activeDbPath-shm']) {
      final f = File(sidecar);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {
          await f.writeAsBytes([], flush: true);
        }
      }
    }

    final activeFile = File(activeDbPath);
    try {
      if (await activeFile.exists()) await activeFile.delete();
      await source.copy(activeDbPath);
    } catch (_) {
      await activeFile.writeAsBytes(await source.readAsBytes(), flush: true);
    }
  }

  /// Restores a full backup with 5-stage safety, integrity validation, and automatic rollback.
  ///
  /// Returns `false` when the backup is rejected or the restore fails and the
  /// previous data was put back; [lastRestoreError] then says why.
  Future<bool> restoreFullBackupPackage(File zipFile) async {
    AppLogger.info('Restore started', category: LogCategory.restore);
    lastRestoreError = null;
    final docsDir = await _getDocsDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final tempDir = Directory(p.join(docsDir.path, 'restore_temp_$timestamp'));
    final safetyDir = Directory(
      p.join(docsDir.path, 'restore_safety_$timestamp'),
    );

    try {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      await tempDir.create(recursive: true);

      if (!await zipFile.exists() || await zipFile.length() == 0) {
        throw const BackupException('The backup file is empty.');
      }
      // Stage 1 extracts and verifies the manifest and staged DB checksum.
      await _extractAndValidateArchive(zipFile, tempDir, includeReceipts: true);

      // Stage 2: Validate the staged SQLite database before any active data changes.
      final stagedDbFile = File(p.join(tempDir.path, AppConstants.dbFileName));

      // Stage 3: Validate staged DB (integrity, schema version, tables)
      await _checkStagedDatabase(stagedDbFile);

      // Stage 4: Create safety backup of current active database & receipts
      if (await safetyDir.exists()) await safetyDir.delete(recursive: true);
      await safetyDir.create(recursive: true);

      final activeDb = await DatabaseHelper.instance.database;
      final activeDbPath = activeDb.path;

      if (activeDbPath != ':memory:') {
        // Truncate active WAL before copying safety backup
        try {
          await activeDb.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        } catch (_) {}

        final activeDbFile = File(activeDbPath);
        if (await activeDbFile.exists()) {
          await activeDbFile.copy(
            p.join(safetyDir.path, AppConstants.dbFileName),
          );
        }

        final activeReceiptsDir = Directory(p.join(docsDir.path, 'receipts'));
        if (await activeReceiptsDir.exists()) {
          final safetyReceiptsDir = Directory(
            p.join(safetyDir.path, 'receipts'),
          );
          await safetyReceiptsDir.create(recursive: true);
          await for (final entity in activeReceiptsDir.list(recursive: true)) {
            if (entity is File) {
              final rel = p.relative(entity.path, from: activeReceiptsDir.path);
              final target = File(p.join(safetyReceiptsDir.path, rel));
              await target.parent.create(recursive: true);
              await entity.copy(target.path);
            }
          }
        }

        // Stage 5: Replace active database. Nothing else may use the database
        // while the file is swapped.
        await DatabaseHelper.instance.runMaintenance(() async {
          await _replaceDatabaseFile(activeDbPath, stagedDbFile);

          // Replace receipts
          final stagedReceipts = Directory(p.join(tempDir.path, 'receipts'));
          if (await stagedReceipts.exists()) {
            if (!await activeReceiptsDir.exists()) {
              await activeReceiptsDir.create(recursive: true);
            }
            await for (final entity in stagedReceipts.list(recursive: true)) {
              if (entity is File) {
                final relativePath = p.relative(
                  entity.path,
                  from: stagedReceipts.path,
                );
                final targetPath = p.join(activeReceiptsDir.path, relativePath);
                final targetFile = File(targetPath);
                await targetFile.parent.create(recursive: true);
                await entity.copy(targetPath);
              }
            }
          }

          // Reopen (older schemas migrate here) and verify the result. The
          // safety copy stays until every check below passes.
          final restoredDb = await DatabaseHelper.instance.database;
          final quick = await restoredDb.rawQuery('PRAGMA quick_check');
          if (quick.isEmpty || quick.first.values.first != 'ok') {
            throw Exception(
              'Restored database failed quick_check verification',
            );
          }
          final fkViolations = await restoredDb.rawQuery(
            'PRAGMA foreign_key_check',
          );
          if (fkViolations.isNotEmpty) {
            throw Exception(
              'Restored database failed foreign_key_check verification',
            );
          }
        });
        await _clearBudgetAlertMarkers();
      }

      await AppLogger.info(
        'Backup restored successfully',
        category: LogCategory.restore,
      );
      return true;
    } on BackupException catch (e) {
      // Rejected before anything was replaced.
      lastRestoreError = e.message;
      await AppLogger.warning(
        'Restore rejected: ${e.message}',
        category: LogCategory.restore,
      );
      return false;
    } catch (e, stack) {
      lastRestoreError = 'The restore failed and your previous data was kept.';
      await AppLogger.error(
        'Backup restore failed, attempting rollback',
        error: e,
        stackTrace: stack,
        category: LogCategory.restore,
      );
      // Rollback from safety backup
      try {
        final docsDir = await _getDocsDirectory();
        final safetyDbFile = File(
          p.join(safetyDir.path, AppConstants.dbFileName),
        );
        final activeDbPath =
            DatabaseHelper.customDatabasePath ??
            p.join(docsDir.path, AppConstants.dbFileName);

        if (await safetyDbFile.exists() && activeDbPath != ':memory:') {
          await DatabaseHelper.instance.runMaintenance(() async {
            await _replaceDatabaseFile(activeDbPath, safetyDbFile);
            await DatabaseHelper.instance.database;
          });
        }
      } catch (rollbackErr) {
        lastRestoreError = 'The restore failed and your previous data could not be put back automatically.';
        await AppLogger.error(
          'Rollback failed',
          error: rollbackErr,
          category: LogCategory.restore,
        );
      }
      return false;
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
      try {
        if (await safetyDir.exists()) await safetyDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
