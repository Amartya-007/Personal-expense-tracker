import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/services/backup/rust_backup_archive_processor.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late RustBackupArchiveProcessor processor;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('mykhata_rust_bridge_');
    processor = RustBackupArchiveProcessor();
  });

  tearDownAll(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<File> makeArchive({
    required String databaseChecksum,
    String appName = 'MyKhata',
    String database = 'sqlite database fixture',
  }) async {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'manifest.json',
          jsonEncode({
            'version': '1.0',
            'appName': appName,
            'dbChecksum': databaseChecksum,
          }),
        ),
      )
      ..addFile(ArchiveFile.string('mykhata.db', database))
      ..addFile(ArchiveFile.string('receipts/receipt.txt', 'receipt'));
    final file = File(
      p.join(
        tempDir.path,
        'bridge_${DateTime.now().microsecondsSinceEpoch}.zip',
      ),
    );
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  Future<RustArchiveValidationResult?> run(File archive, String label) =>
      processor.validateAndExtract(
        archive: archive,
        destination: Directory(p.join(tempDir.path, label)),
        includeReceipts: true,
      );

  group('flutter_rust_bridge backup archive integration', () {
    test(
      'extracts a valid archive and returns structured validation',
      () async {
        final database = 'sqlite database fixture';
        final archive = await makeArchive(
          databaseChecksum: sha256.convert(utf8.encode(database)).toString(),
        );

        final result = await run(archive, 'valid');

        expect(result, isNotNull);
        expect(result!.isValid, isTrue, reason: result.message);
        expect(
          File(p.join(tempDir.path, 'valid/mykhata.db')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(tempDir.path, 'valid/receipts/receipt.txt')).existsSync(),
          isTrue,
        );
      },
      skip: !Platform.isWindows,
    );

    test('reports checksum mismatches without replacing active data', () async {
      final archive = await makeArchive(databaseChecksum: '00');
      final destination = Directory(p.join(tempDir.path, 'bad_checksum'));
      await destination.create();
      final activeSentinel = File(p.join(destination.path, 'active.txt'));
      await activeSentinel.writeAsString('untouched');

      final result = await processor.validateAndExtract(
        archive: archive,
        destination: destination,
        includeReceipts: true,
      );

      expect(result, isNotNull);
      expect(result!.isValid, isFalse);
      expect(result.errorCode, 'checksumMismatch');
      expect(await activeSentinel.readAsString(), 'untouched');
    }, skip: !Platform.isWindows);

    test(
      'rejects a backup from another app before the restore stage',
      () async {
        final database = 'sqlite database fixture';
        final archive = await makeArchive(
          appName: 'OtherApp',
          databaseChecksum: sha256.convert(utf8.encode(database)).toString(),
        );

        final result = await run(archive, 'wrong_app');

        expect(result, isNotNull);
        expect(result!.isValid, isFalse);
        expect(result.message, 'This is not a MyKhata backup.');
      },
      skip: !Platform.isWindows,
    );
  });
}
