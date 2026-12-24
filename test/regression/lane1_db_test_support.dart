import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/core/database/database_helper.dart';
import 'package:mykhata/data/models/account_model.dart';
import 'package:mykhata/data/models/category_model.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens a fresh real database (current schema) in a temp folder for a lane 1
/// regression test. Call from `setUpAll`; call the returned function from
/// `tearDownAll`.
Future<Future<void> Function()> openTestDatabase(String name) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final dir = await Directory.systemTemp.createTemp('mykhata_$name');
  DatabaseHelper.setCustomDatabasePath(p.join(dir.path, '$name.db'));
  await DatabaseHelper.instance.close();
  return () async {
    await DatabaseHelper.instance.close();
    DatabaseHelper.setCustomDatabasePath(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  };
}

AccountModel testAccount(String id, String name, {double balance = 1000}) {
  final now = DateTime.now();
  return AccountModel(
    id: id,
    name: name,
    currentBalance: balance,
    initialBalance: balance,
    createdAt: now,
    updatedAt: now,
  );
}

CategoryModel testCategory(String id, String name, {String type = 'expense'}) =>
    CategoryModel(
      id: id,
      name: name,
      icon: 'category',
      color: 0xFF9E9E9E,
      type: type,
      createdAt: DateTime.now(),
    );
