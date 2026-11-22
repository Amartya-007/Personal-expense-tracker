import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../data/models/category_model.dart';
import '../../../data/repositories/category_repository.dart';
import '../../widgets/app_sheets.dart';

/// Asks which category should take over everything that still uses
/// [category]. Resolves to the chosen category id, or null if dismissed.
/// Nothing is deleted here: the caller moves the rows and then deletes.
Future<String?> showCategoryReassignSheet(
  BuildContext context, {
  required CategoryModel category,
  required CategoryUsage usage,
  required List<CategoryModel> candidates,
}) {
  return AppBottomSheet.show<String>(
    context,
    title: 'Move items before deleting',
    builder: (ctx) {
      final p = ctx.palette;
      if (candidates.isEmpty) {
        return Text(
          'There is no other ${category.type} category to move them to. '
          'Add one first.',
          style: AppText.body(p.muted),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${category.name} is used by ${usage.summary}. '
            'Pick the category that should take them over. '
            'Nothing is deleted from your history.',
            style: AppText.body(p.muted),
          ),
          const SizedBox(height: 12),
          for (final c in candidates)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Text(
                AppColors.getCategoryEmoji(c.name),
                style: const TextStyle(fontSize: 22),
              ),
              title: Text(c.name),
              onTap: () => Navigator.pop(ctx, c.id),
            ),
        ],
      );
    },
  );
}
