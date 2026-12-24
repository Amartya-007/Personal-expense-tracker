import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/theme/app_palette.dart';
import '../../../data/models/tag_model.dart';
import '../../../data/repositories/tag_repository.dart';
import '../../providers/tag_providers.dart';
import '../../providers/transaction_providers.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/list_widgets.dart';

class TagsManagementScreen extends ConsumerWidget {
  const TagsManagementScreen({super.key});

  Future<void> _refreshDependents(WidgetRef ref) async {
    ref.invalidate(tagsListProvider);
    ref.invalidate(recentTransactionsProvider);
    ref.invalidate(transactionDetailProvider);
    await ref.read(transactionListProvider.notifier).reloadAll();
  }

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    // `tags.name` is UNIQUE COLLATE NOCASE and the repository inserts with
    // ConflictAlgorithm.ignore, so validate case-insensitively in the UI.
    final existing = ref.read(tagsListProvider).value ?? const <TagModel>[];
    final values = await showFieldsSheet(
      context,
      title: 'Add tag',
      submitLabel: 'Add tag',
      fields: [
        FieldSpec(
          label: 'Tag name',
          hint: 'e.g. College, Travel',
          required: true,
          maxLength: 25,
          showCounter: true,
          validator: (value) =>
              existing.any((t) => t.name.toLowerCase() == value.toLowerCase())
              ? 'A tag with this name already exists.'
              : null,
        ),
      ],
    );
    if (values == null || !context.mounted) return;

    await ref
        .read(tagRepositoryProvider)
        .createTag(TagModel(id: const Uuid().v4(), name: values[0]));
    ref.invalidate(tagsListProvider);
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    TagModel tag,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final existing = ref.read(tagsListProvider).value ?? const <TagModel>[];
    final values = await showFieldsSheet(
      context,
      title: 'Rename tag',
      submitLabel: 'Save changes',
      fields: [
        FieldSpec(
          label: 'Tag name',
          hint: 'e.g. College, Travel',
          initial: tag.name,
          required: true,
          maxLength: 25,
          showCounter: true,
          validator: (value) => existing.any(
            (t) =>
                t.id != tag.id && t.name.toLowerCase() == value.toLowerCase(),
          )
              ? 'A tag with this name already exists.'
              : null,
        ),
      ],
    );
    if (values == null || !context.mounted) return;

    final nextName = values[0];
    if (nextName == tag.name) return;

    try {
      await ref
          .read(tagRepositoryProvider)
          .updateTag(TagModel(id: tag.id, name: nextName));
      await _refreshDependents(ref);
      messenger.showSnackBar(
        SnackBar(content: Text('Renamed tag to "#$nextName".')),
      );
    } on DuplicateTagException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.toString())));
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not rename "#${tag.name}".')),
      );
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    TagModel tag,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(tagRepositoryProvider);
    final count = await repo.getUsageCount(tag.id);
    if (!context.mounted) return;

    final message = count > 0
        ? 'Used by $count transaction${count == 1 ? '' : 's'}. Deleting this tag '
              'removes it from those transactions, without deleting the transactions.'
        : 'This tag will be permanently deleted.';

    final ok = await confirmDestructive(
      context,
      title: 'Delete #${tag.name}?',
      message: message,
    );
    if (!ok) return;

    await repo.deleteTag(tag.id);
    await _refreshDependents(ref);
    messenger.showSnackBar(
      SnackBar(content: Text('Deleted tag "#${tag.name}".')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;

    return ManagementScaffold<TagModel>(
      title: 'Tags',
      items: ref.watch(tagsListProvider),
      emptyEmoji: '#️⃣',
      emptyTitle: 'No tags yet',
      emptyMessage:
          'Tags let you group transactions across categories, like a trip.',
      addLabel: 'Add tag',
      onAdd: () => _add(context, ref),
      rowBuilder: (context, tag) => ListRowTile(
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: p.primarySoft,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.label_outline_rounded, size: 20, color: p.primary),
        ),
        title: tag.name,
        onTap: () => _edit(context, ref, tag),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Rename tag',
              icon: Icon(Icons.edit_outlined, size: 20, color: p.muted),
              onPressed: () => _edit(context, ref, tag),
            ),
            IconButton(
              tooltip: 'Delete tag',
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: p.expense,
              ),
              onPressed: () => _delete(context, ref, tag),
            ),
          ],
        ),
      ),
    );
  }
}
