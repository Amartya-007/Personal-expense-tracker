import 'dart:io';

import 'package:csv/csv.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../../core/utils/amount_input.dart' show kMaxAmount;
import '../../core/utils/money.dart';
import '../../data/models/account_model.dart';
import '../../data/models/category_model.dart';
import '../../data/models/transaction_model.dart';
import '../../data/repositories/transaction_repository.dart';

class ImportErrorRow {
  final int rowIndex;
  final String message;

  ImportErrorRow({required this.rowIndex, required this.message});
}

/// What the preview decided about one CSV row.
enum CsvRowStatus { newRow, duplicate, ambiguous, invalid }

/// One CSV row after parsing, for the preview list (search and status filter).
class CsvPreviewRow {
  final int rowIndex;
  final CsvRowStatus status;
  final String description;
  final String? message;
  final TransactionModel? transaction;

  const CsvPreviewRow({
    required this.rowIndex,
    required this.status,
    required this.description,
    this.message,
    this.transaction,
  });
}

class CsvPreviewResult {
  final int totalRows;
  final int validCount;
  final int duplicateCount;
  final int rejectedCount;

  /// Rows that look like another row of the same file but are not provably
  /// the same transaction. They are never dropped: the user decides, and
  /// they are not imported unless passed to [ImportService.executeCsvImport].
  final int ambiguousCount;
  final List<TransactionModel> validTransactions;
  final List<TransactionModel> ambiguousTransactions;
  final List<ImportErrorRow> errors;

  /// Every data row in file order, with its status.
  final List<CsvPreviewRow> rows;

  CsvPreviewResult({
    required this.totalRows,
    required this.validCount,
    required this.duplicateCount,
    required this.rejectedCount,
    required this.validTransactions,
    required this.errors,
    this.ambiguousCount = 0,
    this.ambiguousTransactions = const [],
    this.rows = const [],
  });
}

class ImportService {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;
  final Uuid _uuid = const Uuid();

  static String _norm(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Duplicate key: date, amount in paise, type, normalised description and
  /// account. The same key means the same transaction.
  static String _key(TransactionModel t) =>
      '${t.date.millisecondsSinceEpoch}|${Money.toPaise(t.amount)}|${t.type}|${_norm(t.description)}|${t.accountId}';

  /// Every field of an imported row, so two rows with the same key can be told
  /// apart (different note, category, payment method or destination).
  static String _fullKey(TransactionModel t) =>
      '${_key(t)}|${t.categoryId}|${_norm(t.paymentMethod)}|${_norm(t.note ?? '')}|${t.destinationAccountId}';

  /// Previews a CSV file for import without writing any data to database.
  Future<CsvPreviewResult> previewCsvImport(File csvFile) async {
    AppLogger.info(
      'CSV import preview started',
      category: LogCategory.importData,
    );
    try {
      final content = await csvFile.readAsString();
      // The converter splits rows on one fixed EOL (default CRLF), so a file
      // saved with LF endings was read as a single row and rejected as empty.
      final rows = const CsvToListConverter(eol: '\n')
          .convert(content.replaceAll('\r\n', '\n'));

      if (rows.length < 2) {
        return CsvPreviewResult(
          totalRows: 0,
          validCount: 0,
          duplicateCount: 0,
          rejectedCount: 0,
          validTransactions: [],
          errors: [
            ImportErrorRow(
              rowIndex: 0,
              message: 'CSV file is empty or missing data rows.',
            ),
          ],
        );
      }

      final db = await _dbHelper.database;
      final accounts = (await db.query(
        'accounts',
        where: 'is_active = 1',
      )).map(AccountModel.fromMap).toList();
      final categories = (await db.query('categories'))
          .map(CategoryModel.fromMap)
          .toList();

      AccountModel? findAccount(String name) {
        for (final a in accounts) {
          if (_norm(a.name) == _norm(name)) return a;
        }
        return null;
      }

      CategoryModel? findCategory(String name, String type) {
        for (final c in categories) {
          if (_norm(c.name) == _norm(name) && c.type == type) return c;
        }
        return null;
      }

      final previewRows = <CsvPreviewRow>[];
      final errors = <ImportErrorRow>[];
      final parsed = <({int index, TransactionModel tx, String? csvId})>[];

      void invalid(int index, String message, [String description = '']) {
        errors.add(ImportErrorRow(rowIndex: index, message: message));
        previewRows.add(
          CsvPreviewRow(
            rowIndex: index,
            status: CsvRowStatus.invalid,
            description: description,
            message: message,
          ),
        );
      }

      String cell(List<dynamic> row, int i) =>
          row.length > i ? (row[i]?.toString().trim() ?? '') : '';

      for (int i = 1; i < rows.length; i++) {
        final row = rows[i];
        if (row.isEmpty || row.every((c) => c.toString().trim().isEmpty)) {
          continue;
        }
        final index = i + 1;

        if (row.length < 4) {
          invalid(
            index,
            'Insufficient columns (expected at least Date, Type, Amount, Description).',
          );
          continue;
        }

        try {
          final csvId = cell(row, 0);
          final dateStr = cell(row, 1);
          final typeStr = cell(row, 2).toLowerCase();
          final amountVal = double.tryParse(cell(row, 3).replaceAll(',', ''));
          final descStr = cell(row, 4).isEmpty && row.length <= 4
              ? 'Imported Expense'
              : cell(row, 4);
          final catName = cell(row, 5);
          final pmStr = cell(row, 6);
          final accName = cell(row, 7);
          final destName = cell(row, 8);
          final noteStr = cell(row, 9);

          if (amountVal == null || !amountVal.isFinite || amountVal <= 0) {
            invalid(index, 'Invalid or non-positive amount.', descStr);
            continue;
          }
          if (amountVal > kMaxAmount) {
            invalid(index, 'Amount is above the maximum allowed.', descStr);
            continue;
          }
          if (descStr.isEmpty) {
            invalid(index, 'Description cannot be empty.');
            continue;
          }

          final type = typeStr.isEmpty ? 'expense' : typeStr;
          if (type != 'expense' && type != 'income' && type != 'transfer') {
            invalid(
              index,
              'Unknown type "$typeStr" (use expense, income or transfer).',
              descStr,
            );
            continue;
          }

          DateTime date;
          if (dateStr.isEmpty) {
            date = DateTime.now();
          } else {
            final ms = int.tryParse(dateStr);
            final parsedDate = ms != null
                ? DateTime.fromMillisecondsSinceEpoch(ms)
                : DateTime.tryParse(dateStr);
            if (parsedDate == null) {
              invalid(index, 'Unreadable date "$dateStr".', descStr);
              continue;
            }
            date = parsedDate;
          }

          final account = findAccount(accName);
          if (account == null) {
            invalid(
              index,
              'Account "$accName" was not found among your active accounts.',
              descStr,
            );
            continue;
          }

          String? destinationId;
          if (type == 'transfer') {
            final dest = findAccount(destName);
            if (dest == null) {
              invalid(
                index,
                'Transfer needs a destination account that exists ("$destName" was not found).',
                descStr,
              );
              continue;
            }
            if (dest.id == account.id) {
              invalid(
                index,
                'Transfer source and destination are the same account.',
                descStr,
              );
              continue;
            }
            destinationId = dest.id;
          }

          String? categoryId;
          if (type != 'transfer' && catName.isNotEmpty) {
            final cat = findCategory(catName, type);
            if (cat == null) {
              invalid(
                index,
                'Category "$catName" was not found for $type.',
                descStr,
              );
              continue;
            }
            categoryId = cat.id;
          }

          final now = DateTime.now();
          parsed.add((
            index: index,
            csvId: csvId.isEmpty ? null : csvId,
            tx: TransactionModel(
              id: _uuid.v4(),
              type: type,
              // Same value the database will hold after the round trip.
              amount: Money.fromPaise(Money.toPaise(amountVal)),
              description: descStr,
              categoryId: categoryId,
              paymentMethod: pmStr.isNotEmpty ? pmStr : 'UPI',
              accountId: account.id,
              destinationAccountId: destinationId,
              date: date,
              note: noteStr.isEmpty ? null : noteStr,
              source: 'csv_import',
              createdAt: now,
              updatedAt: now,
            ),
          ));
        } catch (e) {
          invalid(index, 'Parse failure: $e');
        }
      }

      // Existing rows are read once for the date span of the file.
      final existingKeys = <String>{};
      final existingIds = <String>{};
      if (parsed.isNotEmpty) {
        var minMs = parsed.first.tx.date.millisecondsSinceEpoch;
        var maxMs = minMs;
        for (final p in parsed) {
          final ms = p.tx.date.millisecondsSinceEpoch;
          if (ms < minMs) minMs = ms;
          if (ms > maxMs) maxMs = ms;
        }
        final existing = await db.query(
          'transactions',
          columns: [
            'id',
            'date',
            'amount',
            'type',
            'description',
            'account_id',
          ],
          where: 'deleted_at IS NULL AND date >= ? AND date <= ?',
          whereArgs: [minMs, maxMs],
        );
        for (final m in existing) {
          existingIds.add(m['id'] as String);
          existingKeys.add(
            '${m['date']}|${(m['amount'] as num).round()}|${m['type']}|'
            '${_norm(m['description'] as String)}|${m['account_id']}',
          );
        }
      }

      // Group rows of this file by duplicate key to tell exact repeats from
      // look-alikes.
      final groups =
          <String, List<({int index, TransactionModel tx, String? csvId})>>{};
      for (final p in parsed) {
        groups.putIfAbsent(_key(p.tx), () => []).add(p);
      }

      final valid = <TransactionModel>[];
      final ambiguous = <TransactionModel>[];
      var duplicateCount = 0;
      final seenFull = <String>{};
      final seenIds = <String>{};
      final firstOfGroup = <String>{};

      for (final p in parsed) {
        final tx = p.tx;
        final key = _key(tx);
        final label = tx.description;

        void duplicate(String why) {
          duplicateCount++;
          previewRows.add(
            CsvPreviewRow(
              rowIndex: p.index,
              status: CsvRowStatus.duplicate,
              description: label,
              message: why,
              transaction: tx,
            ),
          );
        }

        if (p.csvId != null &&
            (existingIds.contains(p.csvId) || !seenIds.add(p.csvId!))) {
          duplicate('Already imported (same ID).');
          continue;
        }
        if (existingKeys.contains(key)) {
          duplicate(
            'Same date, amount, type, description and account already exist.',
          );
          continue;
        }
        final full = _fullKey(tx);
        if (!seenFull.add(full)) {
          duplicate('Repeated exactly in this file.');
          continue;
        }
        final groupSize = groups[key]!.length;
        if (groupSize > 1 && !firstOfGroup.add(key)) {
          // Same key as an earlier row but other details differ.
          ambiguous.add(tx);
          previewRows.add(
            CsvPreviewRow(
              rowIndex: p.index,
              status: CsvRowStatus.ambiguous,
              description: label,
              message: 'Looks like another row in this file but details differ. Not imported unless you include it.',
              transaction: tx,
            ),
          );
          continue;
        }
        valid.add(tx);
        previewRows.add(
          CsvPreviewRow(
            rowIndex: p.index,
            status: CsvRowStatus.newRow,
            description: label,
            transaction: tx,
          ),
        );
      }

      previewRows.sort((a, b) => a.rowIndex.compareTo(b.rowIndex));
      final rejectedCount = errors.length;

      AppLogger.info(
        'CSV import preview completed',
        category: LogCategory.importData,
        details:
            '${previewRows.length} rows, ${valid.length} new, '
            '$duplicateCount duplicate, ${ambiguous.length} ambiguous, $rejectedCount invalid',
      );
      return CsvPreviewResult(
        totalRows: previewRows.length,
        validCount: valid.length,
        duplicateCount: duplicateCount,
        rejectedCount: rejectedCount,
        ambiguousCount: ambiguous.length,
        validTransactions: valid,
        ambiguousTransactions: ambiguous,
        errors: errors,
        rows: previewRows,
      );
    } catch (e, st) {
      await AppLogger.error(
        'previewCsvImport failed',
        error: e,
        stackTrace: st,
        category: LogCategory.importData,
      );
      return CsvPreviewResult(
        totalRows: 0,
        validCount: 0,
        duplicateCount: 0,
        rejectedCount: 0,
        validTransactions: [],
        errors: [
          ImportErrorRow(rowIndex: 0, message: 'Could not read CSV file: $e'),
        ],
      );
    }
  }

  /// Executes CSV import inside one atomic SQLite transaction. Each row goes
  /// through [TransactionRepository.createTransactionTxn], so balances follow
  /// the same rules as a transaction added by hand; any failure rolls back
  /// everything.
  Future<bool> executeCsvImport(List<TransactionModel> transactions) async {
    if (transactions.isEmpty) return true;

    AppLogger.info(
      'CSV import started',
      category: LogCategory.importData,
      details: '${transactions.length} transactions',
    );
    final db = await _dbHelper.database;
    final repo = TransactionRepository();
    try {
      await db.transaction((txn) async {
        for (final tx in transactions) {
          await repo.createTransactionTxn(txn, tx, learnRules: false);
        }
      });
      await AppLogger.info(
        'CSV import completed',
        category: LogCategory.importData,
        details: '${transactions.length} transactions',
      );
      return true;
    } catch (e, st) {
      await AppLogger.error(
        'executeCsvImport failed and rolled back',
        error: e,
        stackTrace: st,
        category: LogCategory.importData,
      );
      return false;
    }
  }
}
