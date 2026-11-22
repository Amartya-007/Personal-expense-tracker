import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/repositories/account_repository.dart';
import 'package:mykhata/data/repositories/category_repository.dart';
import 'package:mykhata/services/import/import_service.dart';
import 'package:path/path.dart' as p;

import 'lane1_db_test_support.dart';

const _header = 'ID,Date,Type,Amount,Description,Category,Payment Method,Account,Destination Account,Note';

void main() {
  late Future<void> Function() close;
  late Directory tmp;
  final service = ImportService();

  setUpAll(() async {
    close = await openTestDatabase('lane1_csv');
    tmp = await Directory.systemTemp.createTemp('lane1_csv_files');
  });
  tearDownAll(() async {
    await close();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  setUp(() async {
    final db = await DatabaseHelper.instance.database;
    for (final t in ['transactions', 'categories', 'accounts']) {
      await db.delete(t);
    }
    final accounts = AccountRepository();
    await accounts.createAccount(testAccount('a1', 'Bank'));
    await accounts.createAccount(testAccount('a2', 'Wallet'));
    await CategoryRepository().createCategory(testCategory('food', 'Food'));
  });

  Future<CsvPreviewResult> preview(List<String> lines) async {
    final f = File(p.join(tmp.path, '${DateTime.now().microsecondsSinceEpoch}.csv'));
    await f.writeAsString([_header, ...lines].join('\n'));
    return service.previewCsvImport(f);
  }

  test('a transfer keeps its destination and moves money between accounts', () async {
    final r = await preview(['x,2024-05-01T10:00:00.000,transfer,100,Move,,UPI,Bank,Wallet,']);
    expect(r.validCount, 1);
    expect(r.validTransactions.single.destinationAccountId, 'a2');
    expect(await service.executeCsvImport(r.validTransactions), isTrue);

    final accounts = AccountRepository();
    expect((await accounts.getAccountById('a1'))!.currentBalance, 900);
    expect((await accounts.getAccountById('a2'))!.currentBalance, 1100);
  });

  test('unknown account, unknown category and bad transfers become row errors', () async {
    final r = await preview([
      'a,2024-05-01T10:00:00.000,expense,10,A,Food,UPI,Nowhere,,',
      'b,2024-05-01T10:00:00.000,expense,10,B,Nothing,UPI,Bank,,',
      'c,2024-05-01T10:00:00.000,transfer,10,C,,UPI,Bank,Bank,',
      'd,2024-05-01T10:00:00.000,expense,99999999999999,D,Food,UPI,Bank,,',
    ]);
    expect(r.validCount, 0);
    expect(r.rejectedCount, 4);
    expect(r.rows.every((x) => x.status == CsvRowStatus.invalid), isTrue);
  });

  test('exact repeat in the file is a duplicate, look-alike with other details is ambiguous and kept', () async {
    final r = await preview([
      'a,2024-05-01T10:00:00.000,expense,10,Tea,Food,UPI,Bank,,',
      'b,2024-05-01T10:00:00.000,expense,10,Tea,Food,UPI,Bank,,',
      'c,2024-05-01T10:00:00.000,expense,10,Tea,Food,Cash,Bank,,second cup',
    ]);
    expect(r.validCount, 1);
    expect(r.duplicateCount, 1);
    expect(r.ambiguousCount, 1);
    expect(r.ambiguousTransactions, hasLength(1));
    expect(r.rows.map((x) => x.status), [
      CsvRowStatus.newRow,
      CsvRowStatus.duplicate,
      CsvRowStatus.ambiguous,
    ]);
  });

  test('importing the same file twice skips every row the second time', () async {
    final lines = ['a,2024-05-01T10:00:00.000,expense,10,Tea,Food,UPI,Bank,,'];
    final first = await preview(lines);
    expect(await service.executeCsvImport(first.validTransactions), isTrue);
    final second = await preview(lines);
    expect(second.validCount, 0);
    expect(second.duplicateCount, 1);
  });
}
