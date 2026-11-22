import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:flutter/services.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/text_sanitizer.dart';
import '../../../data/models/category_model.dart';
import '../../../data/repositories/category_repository.dart';
import '../../providers/category_providers.dart';
import '../../providers/transaction_providers.dart';
import '../../widgets/segmented_tabs.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/list_widgets.dart';
import 'category_reassign_sheet.dart';

class CategoriesManagementScreen extends ConsumerWidget {
  const CategoriesManagementScreen({super.key});

  Future<void> _add(
    BuildContext context,
    WidgetRef ref,
    int existingCount,
  ) async {
    final result = await AppBottomSheet.show<({String name, String type})>(
      context,
      title: 'Add category',
      builder: (_) => const _CategoryForm(),
    );
    if (result == null || !context.mounted) return;

    final palette = AppColors.categoryPalette;
    final cat = CategoryModel(
      id: const Uuid().v4(),
      name: result.name,
      icon: 'category',
      color: palette[existingCount % palette.length].toARGB32(),
      type: result.type,
      createdAt: DateTime.now(),
    );

    await ref.read(categoryRepositoryProvider).createCategory(cat);
    _refreshCategories(ref);
  }

  /// The Add Transaction screen reads the expense/income lists, so those must
  /// reload too, otherwise a new category is missing there until restart.
  void _refreshCategories(WidgetRef ref) {
    ref.invalidate(categoriesListProvider);
    ref.invalidate(expenseCategoriesProvider);
    ref.invalidate(incomeCategoriesProvider);
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CategoryModel category,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(categoryRepositoryProvider);
    try {
      final usage = await repo.getUsage(category.id);
      if (!context.mounted) return;

      String? replacementId;
      if (usage.isUsed) {
        final all = ref.read(categoriesListProvider).value ?? const [];
        replacementId = await showCategoryReassignSheet(
          context,
          category: category,
          usage: usage,
          candidates: [
            for (final c in all)
              if (c.id != category.id && c.type == category.type) c,
          ],
        );
        if (replacementId == null || !context.mounted) return;
      }

      final ok = await confirmDestructive(
        context,
        title: 'Delete ${category.name}?',
        message: usage.isUsed
            ? '${usage.summary} will move to the category you picked. '
                  'Then ${category.name} will be removed.'
            : 'This category will be removed.',
      );
      if (!ok) return;

      final merged = await repo.deleteCategory(
        category.id,
        replacementCategoryId: replacementId,
      );
      _refreshCategories(ref);
      await ref.read(transactionListProvider.notifier).reloadAll();
      if (merged > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$merged budget${merged == 1 ? '' : 's'} merged into the '
              'existing budget of the chosen category.',
            ),
          ),
        );
      }
    } on CategoryInUseException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not delete ${category.name}.')),
      );
    }
  }
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final async = ref.watch(categoriesListProvider);
    final count = async.value?.length ?? 0;

    return ManagementScaffold<CategoryModel>(
      title: 'Categories',
      items: async,
      emptyEmoji: '🗂',
      emptyTitle: 'No categories',
      emptyMessage: 'Add a category to organise your spending.',
      addLabel: 'Add category',
      onAdd: () => _add(context, ref, count),
      rowBuilder: (context, c) => ListRowTile(
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Color(c.color).withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Text(
            AppColors.getCategoryEmoji(c.name),
            style: const TextStyle(fontSize: 19),
          ),
        ),
        title: c.name,
        subtitle: c.type == 'income' ? 'Income' : 'Expense',
        trailing: c.isDefault
            ? null
            : IconButton(
                tooltip: 'Delete category',
                icon: Icon(Icons.delete_outline_rounded, color: p.expense),
                onPressed: () => _delete(context, ref, c),
              ),
      ),
    );
  }
}

class _CategoryForm extends StatefulWidget {
  const _CategoryForm();

  @override
  State<_CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends State<_CategoryForm> {
  final TextEditingController _name = TextEditingController();
  String _type = 'expense';
  bool _showError = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = TextSanitizer.singleLine(_name.text);
    if (name.isEmpty) {
      setState(() => _showError = true);
      return;
    }
    Navigator.pop(context, (name: name, type: _type));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          textInputAction: TextInputAction.done,
          maxLength: 30,
          inputFormatters: [LengthLimitingTextInputFormatter(30)],
          // Live: flag a blank name immediately after the user edits it.
          onChanged: (v) {
            final blank = TextSanitizer.singleLine(v).isEmpty;
            if (blank != _showError) setState(() => _showError = blank);
          },
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Category name',
            errorText: _showError ? 'This field is required.' : null,
          ),
        ),
        const SizedBox(height: 14),
        Text('Type', style: AppText.section(p.muted)),
        const SizedBox(height: 8),
        SegmentedTabs(
          options: const ['Expense', 'Income'],
          selected: _type[0].toUpperCase() + _type.substring(1),
          onSelected: (label) => setState(() => _type = label.toLowerCase()),
        ),
        const SizedBox(height: 16),
        PrimaryButton(label: 'Add category', onPressed: _submit),
      ],
    );
  }
}
