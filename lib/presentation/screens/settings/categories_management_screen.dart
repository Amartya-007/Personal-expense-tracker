import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/category_icons.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/text_sanitizer.dart';
import '../../../data/models/category_model.dart';
import '../../../data/repositories/category_repository.dart';
import '../../providers/budget_providers.dart';
import '../../providers/category_providers.dart';
import '../../providers/insights_providers.dart';
import '../../providers/recurring_providers.dart';
import '../../providers/transaction_providers.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/list_widgets.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/segmented_tabs.dart';
import 'category_reassign_sheet.dart';

class CategoriesManagementScreen extends ConsumerWidget {
  const CategoriesManagementScreen({super.key});

  Future<void> _refreshDependents(WidgetRef ref) async {
    ref.invalidate(categoriesListProvider);
    ref.invalidate(expenseCategoriesProvider);
    ref.invalidate(incomeCategoriesProvider);
    ref.invalidate(categoryRulesProvider);
    ref.invalidate(recentTransactionsProvider);
    ref.invalidate(transactionDetailProvider);
    ref.invalidate(analyticsSummaryProvider);
    ref.invalidate(homeMonthSummaryProvider);
    ref.invalidate(homeInsightsProvider);
    await Future.wait([
      ref.read(transactionListProvider.notifier).reloadAll(),
      ref.read(budgetListProvider.notifier).loadBudgets(),
      ref.read(recurringListProvider.notifier).loadRecurringPayments(),
    ]);
  }

  Future<void> _add(
    BuildContext context,
    WidgetRef ref,
    List<CategoryModel> existing,
  ) async {
    final defaultColor = CategoryIcons
        .selectableColors[existing.length %
            CategoryIcons.selectableColors.length]
        .toARGB32();
    final result = await AppBottomSheet.show<_CategoryFormResult>(
      context,
      title: 'Add category',
      builder: (_) =>
          _CategoryForm(existing: existing, initialColor: defaultColor),
    );
    if (result == null || !context.mounted) return;

    final cat = CategoryModel(
      id: const Uuid().v4(),
      name: result.name,
      icon: result.icon,
      color: result.color,
      type: result.type,
      createdAt: DateTime.now(),
    );

    await ref.read(categoryRepositoryProvider).createCategory(cat);
    await _refreshDependents(ref);
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    CategoryModel category,
    List<CategoryModel> existing,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await AppBottomSheet.show<_CategoryFormResult>(
      context,
      title: 'Edit category',
      builder: (_) => _CategoryForm(
        existing: existing,
        categoryToEdit: category,
        initialColor: category.color,
      ),
    );
    if (result == null || !context.mounted) return;

    final updated = category.copyWith(
      name: result.name,
      icon: result.icon,
      color: result.color,
    );

    try {
      await ref.read(categoryRepositoryProvider).updateCategory(updated);
      await _refreshDependents(ref);
      messenger.showSnackBar(
        SnackBar(content: Text('Updated "${updated.name}".')),
      );
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not update "${category.name}".')),
      );
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    CategoryModel category,
  ) async {
    if (category.isDefault) return;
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
                  'When both categories have a budget for the same period, their limits will be added. '
                  'Historical records are preserved, and ${category.name} will be removed.'
            : 'This category will be removed.',
      );
      if (!ok) return;

      final merged = await repo.deleteCategory(
        category.id,
        replacementCategoryId: replacementId,
      );
      await _refreshDependents(ref);
      if (merged > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$merged budget${merged == 1 ? '' : 's'} combined with the '
              'chosen category\'s existing budget limit.',
            ),
          ),
        );
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text('Deleted "${category.name}".')),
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
    final all = async.value ?? const <CategoryModel>[];

    return ManagementScaffold<CategoryModel>(
      title: 'Categories',
      items: async,
      emptyEmoji: '🗂',
      emptyTitle: 'No categories',
      emptyMessage: 'Add a category to organise your spending.',
      addLabel: 'Add category',
      onAdd: () => _add(context, ref, all),
      rowBuilder: (context, c) => ListRowTile(
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: Color(c.color).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Icon(
            CategoryIcons.iconFor(c.icon),
            size: 21,
            color: Color(c.color),
          ),
        ),
        title: c.name,
        subtitle: c.isDefault
            ? '${c.type == 'income' ? 'Income' : 'Expense'} · Default'
            : (c.type == 'income' ? 'Income' : 'Expense'),
        onTap: () => _edit(context, ref, c, all),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Edit category',
              icon: Icon(Icons.edit_outlined, size: 20, color: p.muted),
              onPressed: () => _edit(context, ref, c, all),
            ),
            if (!c.isDefault)
              IconButton(
                tooltip: 'Delete category',
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: p.expense,
                ),
                onPressed: () => _delete(context, ref, c),
              ),
          ],
        ),
      ),
    );
  }
}

class _CategoryFormResult {
  final String name;
  final String type;
  final String icon;
  final int color;

  const _CategoryFormResult({
    required this.name,
    required this.type,
    required this.icon,
    required this.color,
  });
}

class _CategoryForm extends StatefulWidget {
  final List<CategoryModel> existing;
  final CategoryModel? categoryToEdit;
  final int initialColor;

  const _CategoryForm({
    required this.existing,
    this.categoryToEdit,
    required this.initialColor,
  });

  @override
  State<_CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends State<_CategoryForm> {
  late final TextEditingController _name;
  late String _type;
  late String _icon;
  late int _color;
  String? _error;

  bool get _isEditing => widget.categoryToEdit != null;

  @override
  void initState() {
    super.initState();
    final editing = widget.categoryToEdit;
    _name = TextEditingController(text: editing?.name ?? '');
    _type = editing?.type ?? 'expense';
    _icon = editing?.icon ?? 'category';
    _color = editing?.color ?? widget.initialColor;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _validate(String raw) {
    final name = TextSanitizer.singleLine(raw);
    if (name.isEmpty) return 'This field is required.';
    final duplicate = widget.existing.any(
      (c) =>
          c.id != widget.categoryToEdit?.id &&
          c.type == _type &&
          c.name.toLowerCase() == name.toLowerCase(),
    );
    if (duplicate) {
      return 'A $_type category named "$name" already exists.';
    }
    return null;
  }

  void _submit() {
    final err = _validate(_name.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(
      context,
      _CategoryFormResult(
        name: TextSanitizer.singleLine(_name.text),
        type: _type,
        icon: _icon,
        color: _color,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selectedColor = Color(_color);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Live preview badge
        Center(
          child: Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: selectedColor.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selectedColor.withValues(alpha: 0.35),
                width: 1.5,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              CategoryIcons.iconFor(_icon),
              size: 30,
              color: selectedColor,
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          autofocus: !_isEditing,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          maxLength: 30,
          inputFormatters: [LengthLimitingTextInputFormatter(30)],
          onChanged: (v) {
            final next = _validate(v);
            if (next != _error) setState(() => _error = next);
          },
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Category name',
            errorText: _error,
          ),
        ),
        if (!_isEditing) ...[
          const SizedBox(height: 14),
          Text('Type', style: AppText.section(p.muted)),
          const SizedBox(height: 8),
          SegmentedTabs(
            options: const ['Expense', 'Income'],
            selected: _type[0].toUpperCase() + _type.substring(1),
            onSelected: (label) {
              setState(() {
                _type = label.toLowerCase();
                if (_name.text.isNotEmpty) _error = _validate(_name.text);
              });
            },
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Type: ${_type == 'income' ? 'Income' : 'Expense'}'
            '${widget.categoryToEdit!.isDefault ? ' · Default category (cannot be deleted)' : ''}',
            style: AppText.caption(p.muted),
          ),
        ],
        const SizedBox(height: 16),
        Text('Color', style: AppText.section(p.muted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final color in CategoryIcons.selectableColors)
              Semantics(
                button: true,
                selected: color.toARGB32() == _color,
                label: 'Select color',
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => setState(() => _color = color.toARGB32()),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: color.toARGB32() == _color
                          ? Border.all(color: p.ink, width: 2.5)
                          : null,
                    ),
                    child: color.toARGB32() == _color
                        ? const Icon(
                            Icons.check_rounded,
                            size: 18,
                            color: Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text('Icon', style: AppText.section(p.muted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final key in CategoryIcons.selectableKeys)
              Semantics(
                button: true,
                selected: key == _icon,
                label: key.replaceAll('_', ' '),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _icon = key),
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: key == _icon
                          ? selectedColor.withValues(alpha: 0.18)
                          : p.surface2,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: key == _icon ? selectedColor : p.border,
                        width: key == _icon ? 2 : 1,
                      ),
                    ),
                    child: Icon(
                      CategoryIcons.iconFor(key),
                      size: 20,
                      color: key == _icon ? selectedColor : p.muted,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: _isEditing ? 'Save changes' : 'Add category',
          onPressed: _submit,
        ),
      ],
    );
  }
}
