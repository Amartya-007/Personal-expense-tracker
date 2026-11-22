import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/utils/money.dart';
import 'package:mykhata/core/utils/receipt_paths.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ReceiptPaths.toStored', () {
    test('keeps the part from receipts/ onward', () {
      expect(
        ReceiptPaths.toStored(
          '/data/user/0/com.MyKhata.mykhata/app_flutter/receipts/a.jpg',
        ),
        'receipts/a.jpg',
      );
      expect(
        ReceiptPaths.toStored(
          r'C:\Users\x\Documents\receipts\thumbnails\thumb_a.jpg',
        ),
        'receipts/thumbnails/thumb_a.jpg',
      );
    });

    test('is unchanged for stored values, and files without the folder', () {
      expect(ReceiptPaths.toStored('receipts/a.jpg'), 'receipts/a.jpg');
      expect(
        ReceiptPaths.toStored('receipts/thumbnails/thumb_a.jpg'),
        'receipts/thumbnails/thumb_a.jpg',
      );
      expect(ReceiptPaths.toStored('/tmp/cache/a.jpg'), 'receipts/a.jpg');
    });
  });

  group('ReceiptPaths.resolve', () {
    late Directory docs;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('mykhata_lane0_docs_');
      ReceiptPaths.debugDocumentsDir = docs.path;
    });

    tearDown(() async {
      ReceiptPaths.debugDocumentsDir = null;
      await docs.delete(recursive: true);
    });

    test('joins a stored value onto the documents folder', () async {
      expect(
        await ReceiptPaths.resolve('receipts/thumbnails/thumb_a.jpg'),
        p.join(docs.path, 'receipts', 'thumbnails', 'thumb_a.jpg'),
      );
    });

    test('accepts a legacy absolute path that still exists', () async {
      final legacy = File(p.join(docs.path, 'old', 'receipts', 'b.jpg'));
      await legacy.create(recursive: true);
      expect(await ReceiptPaths.resolve(legacy.path), legacy.path);
    });

    test('maps a legacy absolute path from another install', () async {
      expect(
        await ReceiptPaths.resolve('/data/user/0/other/app_flutter/receipts/c.jpg'),
        p.join(docs.path, 'receipts', 'c.jpg'),
      );
    });
  });

  group('Money', () {
    test('converts rupees to paise and back exactly', () {
      expect(Money.toPaise(99.99), 9999);
      expect(Money.toPaise(0.1 + 0.2), 30);
      expect(Money.fromPaise(123456), 1234.56);
      expect(Money.rupeesFromDb(null), isNull);
      expect(Money.rupeesFromDb(2550.0), 25.5);
      expect(Money.sumPaise([0.1, 0.2, 0.3]), 60);
    });

    test('rejects amounts that are not finite', () {
      expect(() => Money.toPaise(double.nan), throwsArgumentError);
      expect(() => Money.toPaise(double.infinity), throwsArgumentError);
    });
  });
}
