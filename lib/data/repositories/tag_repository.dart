import 'package:sqflite/sqflite.dart';
import '../../core/database/database_helper.dart';
import '../../core/logging/app_logger.dart';
import '../../core/logging/log_category.dart';
import '../models/tag_model.dart';

class TagRepository {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;

  Future<List<TagModel>> getAllTags() async {
    final db = await _dbHelper.database;
    final maps = await db.query('tags', orderBy: 'name ASC');
    return maps.map((m) => TagModel.fromMap(m)).toList();
  }

  Future<void> createTag(TagModel tag) async {
    final db = await _dbHelper.database;
    await db.insert('tags', tag.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
    await AppLogger.info('Tag created', category: LogCategory.settings, details: 'id ${tag.id}');
  }

  /// Renames an existing tag while preserving its ID and all transaction links.
  /// Throws [DuplicateTagException] if another tag already uses [tag.name]
  /// (case-insensitively).
  Future<void> updateTag(TagModel tag) async {
    final trimmed = tag.name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Tag name cannot be empty');
    }
    final db = await _dbHelper.database;
    final dup = await db.rawQuery(
      'SELECT id FROM tags WHERE LOWER(name) = LOWER(?) AND id != ? LIMIT 1',
      [trimmed, tag.id],
    );
    if (dup.isNotEmpty) {
      throw DuplicateTagException(trimmed);
    }
    await db.update(
      'tags',
      {'name': trimmed},
      where: 'id = ?',
      whereArgs: [tag.id],
    );
    await AppLogger.info('Tag updated', category: LogCategory.settings, details: 'id ${tag.id}');
  }

  /// How many transactions currently reference [tagId].
  Future<int> getUsageCount(String tagId) async {
    final db = await _dbHelper.database;
    return Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM transaction_tags WHERE tag_id = ?',
            [tagId],
          ),
        ) ??
        0;
  }

  /// Deletes the tag and its join rows in `transaction_tags` (ON DELETE CASCADE).
  /// Associated transactions are never deleted.
  Future<void> deleteTag(String id) async {
    final db = await _dbHelper.database;
    await db.delete('tags', where: 'id = ?', whereArgs: [id]);
    await AppLogger.info('Deleted tag $id', category: LogCategory.settings);
  }
}

class DuplicateTagException implements Exception {
  final String name;

  const DuplicateTagException(this.name);

  @override
  String toString() => 'A tag named "$name" already exists.';
}
