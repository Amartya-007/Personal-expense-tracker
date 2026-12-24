@Timeout(Duration(seconds: 120))
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/constants/app_constants.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/services/backup/backup_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDir;
  final service = BackupService();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('mykhata_lane3_restore_');
    DatabaseHelper.setCustomDatabasePath(p.join(tempDir.path, 'mykhata.db'));
    await DatabaseHelper.instance.database;
  });

  tearDownAll(() async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  Future<int> accountCount() async {
    final db = await DatabaseHelper.instance.database;
    return (await db.rawQuery('SELECT COUNT(*) AS c FROM accounts')).first['c']
        as int;
  }

  /// Writes a zip with the given entries and returns it.
  Future<File> zipOf(Map<String, List<int>> entries) async {
    final archive = Archive();
    entries.forEach((name, bytes) {
      archive.addFile(ArchiveFile.bytes(name, bytes));
    });
    final file = File(
      p.join(tempDir.path, 'crafted_${DateTime.now().microsecondsSinceEpoch}.zip'),
    );
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  Map<String, List<int>> entriesOf(File zip) => {
    for (final e in ZipDecoder().decodeBytes(zip.readAsBytesSync()))
      if (e.isFile) e.name: e.readBytes()!.toList(),
  };

  test('a backup without a checksum is rejected and data is untouched', () async {
    final good = await service.createFullBackupPackage();
    final entries = entriesOf(good);
    final manifest =
        jsonDecode(utf8.decode(entries['manifest.json']!)) as Map<String, dynamic>
          ..remove('dbChecksum');
    entries['manifest.json'] = utf8.encode(jsonEncode(manifest));
    final before = await accountCount();

    expect(await service.restoreFullBackupPackage(await zipOf(entries)), isFalse);
    expect(service.lastRestoreError, contains('checksum'));
    expect(await accountCount(), before);
  });

  test('a path-traversal entry is rejected', () async {
    final entries = entriesOf(await service.createFullBackupPackage())
      ..['../evil.txt'] = utf8.encode('x');
    final before = await accountCount();

    expect(await service.restoreFullBackupPackage(await zipOf(entries)), isFalse);
    expect(service.lastRestoreError, contains('unsafe'));
    expect(File(p.join(tempDir.parent.path, 'evil.txt')).existsSync(), isFalse);
    expect(await accountCount(), before);
  });

  test('a database from a newer schema is rejected and data is untouched', () async {
    final foreign = p.join(tempDir.path, 'foreign.db');
    final db = await databaseFactory.openDatabase(
      foreign,
      options: OpenDatabaseOptions(
        version: DatabaseHelper.schemaVersion + 1,
        onCreate: (db, _) async {
          await db.execute('CREATE TABLE accounts (id TEXT)');
          await db.execute('CREATE TABLE transactions (id TEXT)');
        },
      ),
    );
    await db.close();
    final dbBytes = await File(foreign).readAsBytes();
    final manifest = {
      'version': AppConstants.backupVersion,
      'appName': AppConstants.appName,
      'dbChecksum': sha256.convert(dbBytes).toString(),
    };
    final before = await accountCount();

    final zip = await zipOf({
      'manifest.json': utf8.encode(jsonEncode(manifest)),
      AppConstants.dbFileName: dbBytes,
    });
    expect(await service.restoreFullBackupPackage(zip), isFalse);
    expect(service.lastRestoreError, contains('newer version'));
    expect(await accountCount(), before);
  });
}
