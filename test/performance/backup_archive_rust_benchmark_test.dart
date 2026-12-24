import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/services/backup/backup_service.dart';
import 'package:mykhata/services/backup/rust_backup_archive_processor.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'compares Dart and Rust restore verification at three database sizes',
    () async {
      if (!Platform.isWindows) return;

      final root = await Directory.systemTemp.createTemp(
        'mykhata_backup_benchmark_',
      );
      final processor = RustBackupArchiveProcessor();
      try {
        final sizes = <(String, int)>[
          ('small', 1 * 1024 * 1024),
          ('medium', 8 * 1024 * 1024),
          ('large', 64 * 1024 * 1024),
        ];
        final results = <String>[];

        final warmupArchive = await _makeArchive(root, 'warmup', 64 * 1024);
        final warmupDestination = Directory(p.join(root.path, 'rust_warmup'));
        final warmup = await processor.validateAndExtract(
          archive: warmupArchive,
          destination: warmupDestination,
          includeReceipts: false,
        );
        if (warmup == null || !warmup.isValid) {
          throw StateError(
            warmup?.message ?? 'Rust archive engine unavailable.',
          );
        }
        await BackupService(useRustArchiveEngine: false)
            .verifyBackupArchive(warmupArchive);
        await warmupDestination.delete(recursive: true);
        await warmupArchive.delete();

        for (final (label, databaseSizeBytes) in sizes) {
          final archive = await _makeArchive(root, label, databaseSizeBytes);

          final dartMeasurements = <_Measurement>[];
          final rustMeasurements = <_Measurement>[];
          for (var iteration = 0; iteration < 3; iteration++) {
            dartMeasurements.add(
              await _measure(
                () =>
                    BackupService(useRustArchiveEngine: false)
                        .verifyBackupArchive(archive),
              ),
            );
            final rustDestination = Directory(
              p.join(root.path, 'rust_${label}_$iteration'),
            );
            rustMeasurements.add(
              await _measure(() async {
                final result = await processor.validateAndExtract(
                  archive: archive,
                  destination: rustDestination,
                  includeReceipts: false,
                );
                if (result == null) {
                  throw StateError('Rust archive engine did not initialize.');
                }
                if (!result.isValid) throw StateError(result.message);
              }),
            );
            if (await rustDestination.exists()) {
              await rustDestination.delete(recursive: true);
            }
          }

          results.add(
            '$label (${_formatBytes(databaseSizeBytes)} database): '
            'Dart ${_medianMilliseconds(dartMeasurements)} ms median / '
            '${_formatBytes(_maxPeakRss(dartMeasurements))} peak RSS increase; '
            'Rust ${_medianMilliseconds(rustMeasurements)} ms median / '
            '${_formatBytes(_maxPeakRss(rustMeasurements))} peak RSS increase',
          );
        }

        // Keep the benchmark output visible under --reporter expanded.
        for (final result in results) {
          // ignore: avoid_print
          print(result);
        }
      } finally {
        if (await root.exists()) await root.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !Platform.isWindows,
  );
}

double _medianMilliseconds(List<_Measurement> measurements) {
  final samples =
      measurements
          .map((measurement) => measurement.elapsed.inMicroseconds)
          .toList()
        ..sort();
  return samples[samples.length ~/ 2] / 1000;
}

int _maxPeakRss(List<_Measurement> measurements) => measurements
    .map((measurement) => measurement.peakRssDeltaBytes)
    .reduce(max);

Future<File> _makeArchive(
  Directory root,
  String label,
  int databaseSizeBytes,
) async {
  final random = Random(0x4d794b68 + databaseSizeBytes);
  final databaseBytes = Uint8List(databaseSizeBytes);
  for (var i = 0; i < databaseBytes.length; i++) {
    databaseBytes[i] = random.nextInt(256);
  }
  final database = File(p.join(root.path, 'db_$label.bin'));
  await database.writeAsBytes(databaseBytes, flush: true);

  final receipt = File(p.join(root.path, 'receipt_$label.bin'));
  final receiptBytes = Uint8List(64 * 1024);
  for (var i = 0; i < receiptBytes.length; i++) {
    receiptBytes[i] = random.nextInt(256);
  }
  await receipt.writeAsBytes(receiptBytes, flush: true);

  final manifest = jsonEncode({
    'version': '1.0',
    'appName': 'MyKhata',
    'dbChecksum': sha256.convert(databaseBytes).toString(),
  });
  final zip = File(p.join(root.path, 'backup_$label.zip'));
  final encoder = ZipFileEncoder()..create(zip.path);
  try {
    encoder.addArchiveFile(ArchiveFile.string('manifest.json', manifest));
    await encoder.addFile(database, 'mykhata.db');
    await encoder.addFile(receipt, 'receipts/receipt.bin');
  } finally {
    await encoder.close();
  }
  await database.delete();
  await receipt.delete();
  return zip;
}

Future<_Measurement> _measure(Future<void> Function() action) async {
  final readyPort = ReceivePort();
  final donePort = ReceivePort();
  await Isolate.spawn(_sampleProcessRss, (
    readyPort.sendPort,
    donePort.sendPort,
  ));
  final (baseline, stopPort) = await readyPort.first as (int, SendPort);
  readyPort.close();
  final stopwatch = Stopwatch()..start();
  var peak = baseline;
  try {
    await action();
  } finally {
    stopwatch.stop();
    stopPort.send(null);
    peak = await donePort.first as int;
    donePort.close();
  }
  return _Measurement(
    elapsed: stopwatch.elapsed,
    peakRssDeltaBytes: max(0, peak - baseline),
  );
}

void _sampleProcessRss((SendPort, SendPort) ports) {
  final commands = ReceivePort();
  final baseline = ProcessInfo.currentRss;
  var peak = baseline;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    peak = max(peak, ProcessInfo.currentRss);
  });
  ports.$1.send((baseline, commands.sendPort));
  commands.listen((_) {
    timer.cancel();
    peak = max(peak, ProcessInfo.currentRss);
    ports.$2.send(peak);
    commands.close();
  });
}

String _formatBytes(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

class _Measurement {
  final Duration elapsed;
  final int peakRssDeltaBytes;

  const _Measurement({required this.elapsed, required this.peakRssDeltaBytes});
}
