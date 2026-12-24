@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _fast = [Duration(milliseconds: 5), Duration(milliseconds: 5)];

void main() {
  late Directory dir;
  late String path;
  late Database holder;
  late Database writer;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mykhata_lane0_lock_');
    path = p.join(dir.path, 'locked.db');
    final options = OpenDatabaseOptions(singleInstance: false);
    holder = await databaseFactoryFfi.openDatabase(path, options: options);
    await holder.execute('CREATE TABLE t (v INTEGER)');
    writer = await databaseFactoryFfi.openDatabase(path, options: options);
    // Another connection holds the write lock.
    await holder.execute('BEGIN EXCLUSIVE');
    await holder.insert('t', {'v': 1});
  });

  tearDown(() async {
    try {
      await holder.execute('ROLLBACK');
    } catch (_) {}
    await holder.close();
    await writer.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('a real SQLITE_BUSY is recognised as a lock error', () async {
    Object? error;
    try {
      await writer.insert('t', {'v': 2});
    } catch (e) {
      error = e;
    }
    expect(error, isNotNull);
    expect(DatabaseHelper.isLockError(error!), isTrue);
    expect(DatabaseHelper.isLockError(StateError('x')), isFalse);
  });

  test('retries while locked, then succeeds once the lock is gone', () async {
    var calls = 0;
    final id = await DatabaseHelper.retryWhileLocked(() async {
      calls++;
      if (calls == 3) await holder.execute('COMMIT');
      return writer.insert('t', {'v': 2});
    }, delays: _fast);

    expect(calls, 3);
    expect(id, greaterThan(0));
    expect(await writer.query('t'), hasLength(2));
  });

  test('gives up with DatabaseLockedException and deletes nothing', () async {
    final filesBefore = dir.listSync().map((f) => f.path).toSet();
    var calls = 0;

    await expectLater(
      DatabaseHelper.retryWhileLocked(() {
        calls++;
        return writer.insert('t', {'v': 2});
      }, delays: _fast),
      throwsA(isA<DatabaseLockedException>()),
    );

    expect(calls, _fast.length + 1);
    expect(dir.listSync().map((f) => f.path).toSet(), filesBefore);
    expect(File(path).existsSync(), isTrue);
  });

  test('other errors are not retried', () async {
    var calls = 0;
    await expectLater(
      DatabaseHelper.retryWhileLocked<void>(() async {
        calls++;
        throw StateError('not a lock');
      }, delays: _fast),
      throwsA(isA<StateError>()),
    );
    expect(calls, 1);
  });
}
