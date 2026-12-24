import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/utils/amount_input.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/keyboard.dart';
import '../../../core/utils/text_sanitizer.dart';
import '../../../data/models/account_model.dart';
import '../../../data/models/category_model.dart';
import '../../../data/models/recurring_payment_model.dart';
import '../../providers/account_providers.dart';
import '../../providers/category_providers.dart';
import '../../providers/recurring_providers.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/async_section.dart';
import '../../widgets/field_decoration.dart';
import '../../widgets/segmented_tabs.dart';
import '../tiffin/tiffin_design.dart';

/// Recurring payments: a list of rules, each tappable to edit, with a visible
/// Active switch and an "Add payment" button pinned above the system bar.
class RecurringPaymentsScreen extends ConsumerWidget {
  const RecurringPaymentsScreen({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref, {
    RecurringPaymentModel? existing,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final accounts = ref.read(accountListProvider).value ?? [];
    final categories = await ref.read(expenseCategoriesProvider.future);
    if (!context.mounted) return;

    if (accounts.isEmpty || categories.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Add an account and an expense category first.'),
        ),
      );
      return;
    }

    final notifier = ref.read(recurringListProvider.notifier);
    final rule = await showTiffinSheet<RecurringPaymentModel>(
      context,
      title: existing == null ? 'Add recurring payment' : 'Edit payment',
      selfScrolling: true,
      bodyBuilder: (sheetContext) => _RecurringForm(
        accounts: accounts,
        categories: categories,
        existing: existing,
        onDelete: existing == null
            ? null
            : () async {
                final ok = await confirmDestructive(
                  sheetContext,
                  title: 'Delete ${existing.name}?',
                  message: 'This payment rule will be permanently deleted. Past transactions it created are kept.',
                );
                if (!ok) return;
                await notifier.deleteRecurringPayment(existing.id);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
              },
      ),
    );
    if (rule == null) return;

    if (existing == null) {
      await notifier.createRecurringPayment(rule);
    } else {
      await notifier.updateRecurringPayment(rule);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Payment updated')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final async = ref.watch(recurringListProvider);
    final media = MediaQuery.of(context);

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: const Text('Recurring payments'),
        backgroundColor: p.background,
        scrolledUnderElevation: 0,
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: TiffinTokens.maxWidth),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              TiffinTokens.page,
              8,
              TiffinTokens.page,
              24,
            ),
            children: [
              AsyncSection<List<RecurringPaymentModel>>(
                value: async,
                errorLabel: 'Could not load recurring payments',
                onRetry: ref
                    .read(recurringListProvider.notifier)
                    .loadRecurringPayments,
                builder: (list) {
                  if (list.isEmpty) return const _Empty();
                  final sorted = [...list]
                    ..sort((a, b) {
                      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
                      return a.nextDueDate.compareTo(b.nextDueDate);
                    });
                  final active = list.where((r) => r.isActive).length;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          '$active active'
                          '${list.length > active ? ' · ${list.length - active} paused' : ''}'
                          '. Tap a payment to edit it.',
                          style: TextStyle(color: p.muted, fontSize: 14),
                        ),
                      ),
                      for (final r in sorted)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _RuleCard(
                            rule: r,
                            onEdit: () => _open(context, ref, existing: r),
                            onToggle: (v) => ref
                                .read(recurringListProvider.notifier)
                                .updateRecurringPayment(
                                  r.copyWith(isActive: v),
                                ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: Container(
        padding: EdgeInsets.fromLTRB(
          TiffinTokens.page,
          12,
          TiffinTokens.page,
          12 + media.viewPadding.bottom,
        ),
        decoration: BoxDecoration(
          color: p.background,
          border: Border(top: BorderSide(color: tiffinHairline(p))),
        ),
        child: FilledButton.icon(
          key: const ValueKey('recurring-add'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => _open(context, ref),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add payment'),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: tiffinSurface(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.repeat_rounded, size: 32, color: p.primary),
          const SizedBox(height: 16),
          Text(
            'Nothing recurring yet',
            style: TextStyle(
              color: p.ink,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Add rent, subscriptions or EMIs and mark them paid from Home when due.',
            style: TextStyle(color: p.muted, fontSize: 15, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({
    required this.rule,
    required this.onEdit,
    required this.onToggle,
  });

  final RecurringPaymentModel rule;
  final VoidCallback onEdit;
  final ValueChanged<bool> onToggle;

  static final _date = DateFormat('d MMM yyyy');

  static String frequencyLabel(String f) =>
      f.isEmpty ? f : f[0].toUpperCase() + f.substring(1);

  /// (text, isUrgent) describing when the rule is next due.
  (String, bool) _due() {
    if (!rule.isActive) return ('Paused', false);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = rule.nextDueDate;
    final days = DateTime(d.year, d.month, d.day).difference(today).inDays;
    if (days < 0) {
      return ('Overdue by ${-days} day${days == -1 ? '' : 's'}', true);
    }
    if (days == 0) return ('Due today', true);
    if (days == 1) return ('Due tomorrow', false);
    return ('Due in $days days', false);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (dueText, urgent) = _due();
    final meta = [
      frequencyLabel(rule.frequency),
      if (rule.accountName != null) rule.accountName!,
    ].join(' · ');

    return Container(
      decoration: tiffinSurface(p),
      child: Column(
        children: [
          Semantics(
            button: true,
            label:
                'Edit ${rule.name}, ${CurrencyFormatter.format(rule.amount)}, $dueText',
            excludeSemantics: true,
            onTap: onEdit,
            child: InkWell(
              key: ValueKey('recurring-edit-${rule.id}'),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(TiffinTokens.rSurface),
              ),
              onTap: onEdit,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(
                          TiffinTokens.rControl,
                        ),
                      ),
                      child: Text(
                        AppColors.getCategoryEmoji(rule.categoryName ?? ''),
                        style: const TextStyle(fontSize: 22),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rule.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: p.ink,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            meta,
                            softWrap: true,
                            style: TextStyle(color: p.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          CurrencyFormatter.format(rule.amount),
                          style: TextStyle(
                            color: rule.isActive ? p.ink : p.muted,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: tiffinHairline(p)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                Icon(
                  urgent ? Icons.error_outline_rounded : Icons.event_rounded,
                  size: 18,
                  color: urgent ? p.expense : p.muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    rule.isActive
                        ? '$dueText · ${_date.format(rule.nextDueDate)}'
                        : dueText,
                    softWrap: true,
                    style: TextStyle(
                      color: urgent ? p.expense : p.muted,
                      fontSize: 13,
                      fontWeight: urgent ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  rule.isActive ? 'Active' : 'Paused',
                  style: TextStyle(color: p.muted, fontSize: 13),
                ),
                const SizedBox(width: 4),
                Semantics(
                  label: '${rule.name} active',
                  child: Switch(
                    key: ValueKey('recurring-active-${rule.id}'),
                    value: rule.isActive,
                    onChanged: onToggle,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecurringForm extends StatefulWidget {
  final List<AccountModel> accounts;
  final List<CategoryModel> categories;
  final RecurringPaymentModel? existing;
  final Future<void> Function()? onDelete;

  const _RecurringForm({
    required this.accounts,
    required this.categories,
    this.existing,
    this.onDelete,
  });

  @override
  State<_RecurringForm> createState() => _RecurringFormState();
}

class _RecurringFormState extends State<_RecurringForm> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final TextEditingController _amount = TextEditingController(
    text: _initialAmount(widget.existing?.amount),
  );
  late String _frequency = widget.existing?.frequency ?? 'monthly';
  late String _accountId = _pick(
    widget.accounts.map((a) => a.id),
    widget.existing?.accountId,
  );
  late String _categoryId = _pick(
    widget.categories.map((c) => c.id),
    widget.existing?.categoryId,
  );
  late DateTime _due = widget.existing?.nextDueDate ?? _defaultDue('monthly');
  String? _nameError;
  String? _amountError;
  bool _busy = false;

  bool get _editing => widget.existing != null;

  /// Falls back to the first item when the saved account or category no longer
  /// exists, so the form still opens.
  static String _pick(Iterable<String> ids, String? wanted) =>
      wanted != null && ids.contains(wanted) ? wanted : ids.first;

  static String _initialAmount(double? v) {
    if (v == null) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  /// First due date one cycle from today.
  static DateTime _defaultDue(String frequency) {
    final now = DateTime.now();
    switch (frequency) {
      case 'weekly':
        return now.add(const Duration(days: 7));
      case 'yearly':
        return DateTime(now.year + 1, now.month, now.day);
      case 'monthly':
      default:
        final month = now.month == 12 ? 1 : now.month + 1;
        final year = now.month == 12 ? now.year + 1 : now.year;
        final lastDay = DateTime(year, month + 1, 0).day;
        return DateTime(year, month, now.day > lastDay ? lastDay : now.day);
    }
  }

  Future<void> _pickDate() async {
    dismissKeyboard();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // Editing an overdue rule must still be able to show its saved date.
    final first = _due.isBefore(today)
        ? DateTime(_due.year, _due.month, _due.day)
        : today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: first,
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _due = picked);
  }

  String? _validateName(String raw) => TextSanitizer.singleLine(raw).isEmpty
      ? 'Give this payment a name.'
      : null;

  void _submit() {
    final name = TextSanitizer.singleLine(_name.text);
    final nameErr = _validateName(_name.text);
    final amtErr = AmountInput.validateAmount(_amount.text, allowZero: false);
    if (nameErr != null || amtErr != null) {
      setState(() {
        _nameError = nameErr;
        _amountError = amtErr;
      });
      return;
    }
    final amount = AmountInput.parseAmount(_amount.text)!;
    final old = widget.existing;

    Navigator.pop(
      context,
      old != null
          ? old.copyWith(
              name: name,
              amount: amount,
              categoryId: _categoryId,
              accountId: _accountId,
              frequency: _frequency,
              nextDueDate: _due,
            )
          : RecurringPaymentModel(
              id: const Uuid().v4(),
              name: name,
              amount: amount,
              categoryId: _categoryId,
              accountId: _accountId,
              paymentMethod: 'UPI',
              frequency: _frequency,
              nextDueDate: _due,
              createdAt: DateTime.now(),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final footerBottom = media.viewInsets.bottom > 0
        ? 0.0
        : media.viewPadding.bottom;
    final account = widget.accounts.firstWhere((a) => a.id == _accountId);
    final category = widget.categories.firstWhere((c) => c.id == _categoryId);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(
              TiffinTokens.page,
              4,
              TiffinTokens.page,
              16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const ValueKey('recurring-name'),
                  controller: _name,
                  autofocus: !_editing,
                  textInputAction: TextInputAction.next,
                  maxLength: 50,
                  style: const TextStyle(fontSize: 16),
                  inputFormatters: [LengthLimitingTextInputFormatter(50)],
                  onChanged: (v) =>
                      setState(() => _nameError = _validateName(v)),
                  decoration: appFieldDecoration(p, hint: 'e.g. Netflix, Rent')
                      .copyWith(
                        labelText: 'Name',
                        errorText: _nameError,
                        counterText: '',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 16,
                        ),
                      ),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('recurring-amount'),
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: const TextStyle(fontSize: 16),
                  inputFormatters: AmountInput.amountFormatters(),
                  onChanged: (v) => setState(
                    () => _amountError = AmountInput.validateAmount(
                      v,
                      allowZero: false,
                    ),
                  ),
                  decoration: appFieldDecoration(p).copyWith(
                    labelText: 'Amount (₹)',
                    errorText: _amountError,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const TiffinSectionLabel('Repeats'),
                SegmentedTabs(
                  options: const ['Weekly', 'Monthly', 'Yearly'],
                  selected: _frequency.isEmpty
                      ? 'Monthly'
                      : _frequency[0].toUpperCase() + _frequency.substring(1),
                  onSelected: (label) => setState(() {
                    _frequency = label.toLowerCase();
                    // Only a new rule gets a fresh default; an existing
                    // due date is the user's, so keep it.
                    if (!_editing) _due = _defaultDue(_frequency);
                  }),
                ),
                const SizedBox(height: 20),
                AppDropdown<AccountModel>(
                  label: 'Pay from',
                  value: account,
                  items: widget.accounts,
                  keyOf: (a) => a.id,
                  labelOf: (a) => a.name,
                  subtitleOf: (a) => CurrencyFormatter.format(a.currentBalance),
                  emojiOf: (a) => a.isPrimary ? '⭐' : '🏦',
                  onChanged: (a) => setState(() => _accountId = a.id),
                ),
                const SizedBox(height: 16),
                AppDropdown<CategoryModel>(
                  label: 'Category',
                  value: category,
                  items: widget.categories,
                  keyOf: (c) => c.id,
                  labelOf: (c) => c.name,
                  emojiOf: (c) => AppColors.getCategoryEmoji(c.name),
                  onChanged: (c) => setState(() => _categoryId = c.id),
                ),
                const SizedBox(height: 16),
                InkWell(
                  key: const ValueKey('recurring-due'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: _pickDate,
                  child: InputDecorator(
                    isEmpty: false,
                    decoration: appFieldDecoration(p).copyWith(
                      labelText: _editing ? 'Next due' : 'First due',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 16,
                      ),
                      suffixIcon: Icon(Icons.event_rounded, color: p.muted),
                    ),
                    child: Text(
                      DateFormat('d MMM yyyy').format(_due),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                      ),
                    ),
                  ),
                ),
                if (widget.onDelete != null) ...[
                  const SizedBox(height: 16),
                  TextButton.icon(
                    key: const ValueKey('recurring-delete'),
                    style: TextButton.styleFrom(
                      foregroundColor: p.expense,
                      minimumSize: const Size.fromHeight(TiffinTokens.minTap),
                    ),
                    onPressed: _busy
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            await widget.onDelete!();
                            if (mounted) setState(() => _busy = false);
                          },
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('Delete payment'),
                  ),
                ],
              ],
            ),
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            TiffinTokens.page,
            12,
            TiffinTokens.page,
            12 + footerBottom,
          ),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tiffinHairline(p))),
          ),
          child: FilledButton(
            key: const ValueKey('recurring-save'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _busy ? null : _submit,
            child: Text(_editing ? 'Save changes' : 'Add payment'),
          ),
        ),
      ],
    );
  }
}
