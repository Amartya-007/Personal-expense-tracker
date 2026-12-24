import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/theme/app_haptics.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/utils/amount_input.dart';
import '../../../core/utils/keyboard.dart';
import '../../../core/utils/text_sanitizer.dart';
import '../../../core/theme/app_text.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../data/models/account_model.dart';
import '../../../data/models/category_model.dart';
import '../../../data/models/receipt_model.dart';
import '../../../data/models/tag_model.dart';
import '../../../data/models/transaction_model.dart';
import '../../../data/models/transaction_split_model.dart';
import '../../../services/location/location_service.dart';
import '../../widgets/app_card.dart';
import '../../../services/receipts/receipt_storage_service.dart';
import '../../providers/account_providers.dart';
import '../../providers/category_providers.dart';
import '../../providers/tag_providers.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/field_decoration.dart';
import '../../widgets/multi_select_field.dart';
import '../../widgets/pressable.dart';
import '../../widgets/primary_button.dart';
import '../../widgets/receipt_image.dart';
import '../../widgets/segmented_tabs.dart';
import '../../providers/settings_providers.dart';
import '../../providers/transaction_providers.dart';

/// Single source of truth for the success-snackbar copy shown after a new
/// transaction is saved, keyed by transaction type. Keeping it here (and
/// top-level) lets both [_AddTransactionScreenState._successMessage] and the
/// widget tests assert the exact wording from one place.
const Map<String, String> kAddTransactionSuccessMessages = {
  'expense': 'Expense added',
  'income': 'Income added',
  'transfer': 'Transfer saved',
};

/// Copy shown when an existing transaction is edited (any type).
const String kAddTransactionEditedMessage = 'Changes saved';

/// Immutable seed used to open the shared add-transaction form pre-filled from
/// a detected SMS. Passing one (with no [AddTransactionScreen.editTransaction])
/// seeds the form and tags the saved [TransactionModel] with `source: 'sms'`
/// plus its SMS linkage fields.
class SmsPrefill {
  final String type;
  final double amount;
  final String? description;
  final String paymentMethod;
  final DateTime date;
  final String? accountId;
  final String? smsMessageId;
  final String? externalReference;

  const SmsPrefill({
    required this.type,
    required this.amount,
    this.description,
    this.paymentMethod = 'UPI',
    required this.date,
    this.accountId,
    this.smsMessageId,
    this.externalReference,
  });
}

class AddTransactionScreen extends ConsumerStatefulWidget {
  final String initialType;
  final TransactionModel? editTransaction;
  final SmsPrefill? smsPrefill;

  const AddTransactionScreen({
    super.key,
    this.initialType = 'expense',
    this.editTransaction,
    this.smsPrefill,
  });

  @override
  ConsumerState<AddTransactionScreen> createState() =>
      _AddTransactionScreenState();
}

class _SplitItem {
  final String id;
  String? categoryId;
  CategoryModel? category;
  final TextEditingController amountController;
  final TextEditingController noteController;

  _SplitItem({
    required this.id,
    this.categoryId,
    this.category,
    required String amountText,
    String noteText = '',
  }) : amountController = TextEditingController(text: amountText),
       noteController = TextEditingController(text: noteText);

  double get amount => double.tryParse(amountController.text.trim()) ?? 0.0;

  void dispose() {
    amountController.dispose();
    noteController.dispose();
  }
}

class _AddTransactionScreenState extends ConsumerState<AddTransactionScreen> {
  late String _type; // 'expense', 'income', 'transfer'
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  final FocusNode _amountFocusNode = FocusNode();
  final FocusNode _descriptionFocusNode = FocusNode();

  CategoryModel? _selectedCategory;
  String _selectedPaymentMethod = 'UPI';
  AccountModel? _selectedAccount;
  AccountModel? _selectedDestinationAccount;
  DateTime _selectedDate = DateTime.now();

  final List<TagModel> _selectedTags = [];
  final List<ReceiptModel> _receipts = [];

  bool _isSplit = false;
  final List<_SplitItem> _splitItems = [];
  String? _splitError;

  LocationResult? _locationResult;
  bool _isSaving = false;
  String? _suggestedCategoryName;
  bool _userPickedCategory = false;

  // Inline field errors (shown under the field, mirroring budget_form's
  // pattern) instead of a Snackbar.
  String? _amountError;
  String? _descriptionError;

  /// Whether the optional "Add details" fields are shown. Collapsed by default
  /// for new transactions, expanded when editing. Toggling only hides widgets —
  /// no field value is reset.
  bool _detailsExpanded = false;

  /// Best-match account id carried from an SMS prefill, used by
  /// [_effectiveAccount] until the user explicitly picks another account.
  String? _prefillAccountId;

  final Uuid _uuid = const Uuid();
  final ReceiptStorageService _receiptService = ReceiptStorageService();
  final LocationService _locationService = LocationService();

  @override
  void initState() {
    super.initState();
    _type =
        widget.editTransaction?.type.toLowerCase() ??
        widget.initialType.toLowerCase();

    _detailsExpanded = widget.editTransaction != null;

    if (widget.editTransaction != null) {
      final tx = widget.editTransaction!;
      _amountController.text = tx.amount.toStringAsFixed(
        tx.amount.truncateToDouble() == tx.amount ? 0 : 2,
      );
      _descriptionController.text = tx.description;
      _selectedPaymentMethod = tx.paymentMethod;
      _selectedDate = tx.date;
      _noteController.text = tx.note ?? '';
      _selectedTags.addAll(tx.tags);
      _receipts.addAll(tx.receipts);

      if (tx.splits.isNotEmpty) {
        _isSplit = true;
        for (final s in tx.splits) {
          _splitItems.add(
            _SplitItem(
              id: s.id,
              categoryId: s.categoryId,
              amountText: s.amount.toStringAsFixed(
                s.amount.truncateToDouble() == s.amount ? 0 : 2,
              ),
              noteText: s.note ?? '',
            ),
          );
        }
      }
    } else if (widget.smsPrefill != null) {
      final prefill = widget.smsPrefill!;
      _type = prefill.type.toLowerCase();
      _amountController.text = prefill.amount.toStringAsFixed(
        prefill.amount.truncateToDouble() == prefill.amount ? 0 : 2,
      );
      _descriptionController.text = prefill.description ?? '';
      _selectedPaymentMethod = prefill.paymentMethod;
      _selectedDate = prefill.date;
      _prefillAccountId = prefill.accountId;
    }

    _captureLocation();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.editTransaction == null) {
        _amountFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _noteController.dispose();
    _amountFocusNode.dispose();
    _descriptionFocusNode.dispose();
    for (final item in _splitItems) {
      item.dispose();
    }
    super.dispose();
  }

  void _toggleSplit(List<CategoryModel> categories) {
    AppHaptics.tap();
    if (_isSplit) {
      setState(() {
        _isSplit = false;
        _splitError = null;
      });
    } else {
      final currentTotal =
          double.tryParse(_amountController.text.trim()) ?? 0.0;
      final initialCat = _effectiveCategory(categories);
      final half1 = currentTotal > 0
          ? (currentTotal / 2).toStringAsFixed(2)
          : '';
      final half2 = currentTotal > 0
          ? (currentTotal - (currentTotal / 2)).toStringAsFixed(2)
          : '';
      setState(() {
        _isSplit = true;
        _splitError = null;
        if (_splitItems.isEmpty) {
          _splitItems.addAll([
            _SplitItem(
              id: _uuid.v4(),
              category: initialCat,
              categoryId: initialCat?.id,
              amountText: half1,
            ),
            _SplitItem(
              id: _uuid.v4(),
              category: categories.length > 1 ? categories[1] : null,
              categoryId: categories.length > 1 ? categories[1].id : null,
              amountText: half2,
            ),
          ]);
        }
      });
    }
  }

  void _addSplitItem(List<CategoryModel> categories) {
    AppHaptics.tap();
    final currentTotal = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final allocated = _splitItems.fold(0.0, (sum, item) => sum + item.amount);
    final remaining = (currentTotal - allocated).clamp(0.0, kMaxAmount);
    final remStr = remaining > 0 ? remaining.toStringAsFixed(2) : '';

    setState(() {
      _splitItems.add(
        _SplitItem(id: _uuid.v4(), category: null, amountText: remStr),
      );
      _splitError = null;
    });
  }

  void _removeSplitItem(int index) {
    AppHaptics.tap();
    if (_splitItems.length <= 2) return;
    setState(() {
      final item = _splitItems.removeAt(index);
      item.dispose();
      _splitError = null;
    });
  }

  void _splitEqually() {
    AppHaptics.tap();
    final total = double.tryParse(_amountController.text.trim()) ?? 0.0;
    if (total <= 0 || _splitItems.isEmpty) return;

    final n = _splitItems.length;
    final baseAmount = (total / n * 100).truncateToDouble() / 100;
    final remainder = ((total - (baseAmount * n)) * 100).round() / 100;

    setState(() {
      for (int i = 0; i < n; i++) {
        final amt = (i == 0) ? (baseAmount + remainder) : baseAmount;
        _splitItems[i].amountController.text = amt.toStringAsFixed(2);
      }
      _splitError = null;
    });
  }

  Future<void> _captureLocation() async {
    // BUG FIX: wrap in try/catch — location is optional and must never crash the screen.
    try {
      final res = await _locationService.getCurrentLocation();
      if (mounted && res != null) {
        setState(() => _locationResult = res);
      }
    } catch (_) {
      // Location unavailable — silently ignore.
    }
  }

  void _onDescriptionChanged(
    String text,
    List<CategoryModel> categories,
    List<({String keyword, String categoryId})> rules,
  ) {
    if (_userPickedCategory || _type != 'expense' || categories.isEmpty) {
      if (_suggestedCategoryName != null) {
        setState(() => _suggestedCategoryName = null);
      }
      return;
    }

    final lower = text.toLowerCase().trim();
    if (lower.isEmpty) {
      if (_suggestedCategoryName != null) {
        setState(() => _suggestedCategoryName = null);
      }
      return;
    }

    CategoryModel? matchedCategory;

    // 1. Check category_rules table (seeded + learned rules)
    for (final rule in rules) {
      if (lower.contains(rule.keyword)) {
        for (final c in categories) {
          if (c.id == rule.categoryId) {
            matchedCategory = c;
            break;
          }
        }
        if (matchedCategory != null) break;
      }
    }

    // 2. If no rule matched, check if description directly contains category name
    if (matchedCategory == null) {
      for (final c in categories) {
        if (lower.contains(c.name.toLowerCase())) {
          matchedCategory = c;
          break;
        }
      }
    }

    if (matchedCategory != null) {
      setState(() {
        _selectedCategory = matchedCategory;
        _suggestedCategoryName = matchedCategory!.name;
      });
    } else {
      if (_suggestedCategoryName != null) {
        setState(() => _suggestedCategoryName = null);
      }
    }
  }

  Future<void> _pickReceipt(ImageSource source) async {
    final txId = widget.editTransaction?.id ?? _uuid.v4();
    final receipt = await _receiptService.captureAndSaveReceipt(source, txId);
    if (receipt != null && mounted) {
      setState(() {
        _receipts.add(receipt);
      });
    }
  }

  /// Consistent, type-specific success copy reused by both the manual add
  /// flow and the single SMS confirm (which routes through this screen).
  String _successMessage() {
    if (widget.editTransaction != null) return kAddTransactionEditedMessage;
    return kAddTransactionSuccessMessages[_type] ??
        kAddTransactionEditedMessage;
  }

  Future<void> _saveTransaction() async {
    if (_isSaving) return;

    final amountStr = _amountController.text.trim();
    final descriptionStr = TextSanitizer.singleLine(
      _descriptionController.text,
    );

    final amtErr = AmountInput.validateAmount(amountStr, allowZero: false);
    if (amtErr != null) {
      setState(() => _amountError = amtErr);
      _amountFocusNode.requestFocus();
      return;
    }
    final amount = AmountInput.parseAmount(amountStr)!;

    if (_type != 'transfer' && descriptionStr.isEmpty) {
      setState(() => _descriptionError = 'Enter a value.');
      _descriptionFocusNode.requestFocus();
      return;
    }

    final accounts = ref.read(accountListProvider).value ?? [];
    // Every transaction, cash included, belongs to an account.
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Add an account first.')));
      return;
    }

    final account = _effectiveAccount(accounts);
    final destination = _effectiveDestination(accounts);
    if (_type == 'transfer') {
      if (account == null ||
          destination == null ||
          account.id == destination.id) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose two different accounts.')),
        );
        return;
      }
    }

    final categories =
        ref
            .read(
              _type == 'income'
                  ? incomeCategoriesProvider
                  : expenseCategoriesProvider,
            )
            .value ??
        const <CategoryModel>[];
    final original = widget.editTransaction;
    final category = _effectiveCategory(categories);
    // An edited transaction keeps its own category unless the user picked
    // another one (even if that category is no longer in the list).
    final categoryId = _type == 'transfer'
        ? null
        : (category?.id ??
              (original != null && original.type.toLowerCase() == _type
                  ? original.categoryId
                  : null));

    if (_isSplit && _type != 'transfer') {
      if (_splitItems.length < 2) {
        setState(() => _splitError = 'Please add at least 2 categories');
        return;
      }
      double totalAllocated = 0.0;
      for (int i = 0; i < _splitItems.length; i++) {
        final item = _splitItems[i];
        if (item.category == null &&
            (item.categoryId == null || item.categoryId!.isEmpty)) {
          setState(() => _splitError = 'Select a category for Split ${i + 1}');
          return;
        }
        if (item.amount <= 0) {
          setState(
            () => _splitError = 'Enter a valid amount for Split ${i + 1}',
          );
          return;
        }
        totalAllocated += item.amount;
      }
      if ((totalAllocated - amount).abs() > 0.01) {
        final diff = (amount - totalAllocated).abs();
        final isOver = totalAllocated > amount;
        setState(
          () => _splitError = isOver
              ? 'Splits exceed total by ₹${diff.toStringAsFixed(2)}'
              : 'Remaining ₹${diff.toStringAsFixed(2)} unallocated',
        );
        return;
      }
    }

    setState(() => _isSaving = true);

    final txId = widget.editTransaction?.id ?? _uuid.v4();
    final finalDesc = _type == 'transfer'
        ? '${account?.name ?? "Account"} → ${destination?.name ?? "Account"}'
        : descriptionStr;

    final isSmsEntry =
        widget.editTransaction == null && widget.smsPrefill != null;

    final splits = (_isSplit && _type != 'transfer')
        ? _splitItems.map((item) {
            return TransactionSplitModel(
              id: item.id.isNotEmpty ? item.id : _uuid.v4(),
              transactionId: txId,
              categoryId: item.category?.id ?? item.categoryId ?? '',
              categoryName: item.category?.name,
              amount: item.amount,
              note:
                  TextSanitizer.singleLine(item.noteController.text).isNotEmpty
                  ? TextSanitizer.singleLine(item.noteController.text)
                  : null,
            );
          }).toList()
        : const <TransactionSplitModel>[];

    final effectiveCatId = splits.isNotEmpty
        ? splits.first.categoryId
        : categoryId;

    final tx = TransactionModel(
      id: txId,
      type: _type,
      amount: amount,
      description: finalDesc,
      categoryId: effectiveCatId,
      paymentMethod: _type == 'transfer' ? 'Bank' : _selectedPaymentMethod,
      source: isSmsEntry ? 'sms' : 'manual',
      smsMessageId: isSmsEntry ? widget.smsPrefill!.smsMessageId : null,
      externalReference: isSmsEntry
          ? widget.smsPrefill!.externalReference
          : null,
      accountId:
          account?.id ??
          original?.accountId ??
          (accounts.isNotEmpty ? accounts.first.id : ''),
      destinationAccountId: _type == 'transfer' ? destination?.id : null,
      date: _selectedDate,
      note: TextSanitizer.multiLine(_noteController.text).isNotEmpty
          ? TextSanitizer.multiLine(_noteController.text)
          : null,
      latitude: _locationResult?.latitude ?? widget.editTransaction?.latitude,
      longitude:
          _locationResult?.longitude ?? widget.editTransaction?.longitude,
      locationName:
          _locationResult?.locationName ?? widget.editTransaction?.locationName,
      tags: _selectedTags,
      receipts: _receipts,
      splits: splits,
      createdAt: widget.editTransaction?.createdAt ?? DateTime.now(),
      updatedAt: DateTime.now(),
    );

    // BUG FIX: try/catch/finally ensures _isSaving always resets, even on DB error.
    try {
      if (widget.editTransaction != null) {
        await ref.read(transactionListProvider.notifier).updateTransaction(tx);
      } else {
        await ref.read(transactionListProvider.notifier).createTransaction(tx);
      }

      if (mounted) {
        AppHaptics.success();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_successMessage()),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save transaction: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = p.isDark;
    final surfaceColor = p.surface;
    final linesColor = p.border;
    final inkColor = p.ink;
    final mutedColor = p.muted;
    final amountColor = _type == 'expense'
        ? p.expense
        : _type == 'income'
        ? p.income
        : p.primary;

    final accounts = ref.watch(accountListProvider).value ?? [];
    final savedTags = ref.watch(tagsListProvider).value ?? const <TagModel>[];
    // Every saved tag, plus any tag this transaction already carries that is
    // not in the list, so nothing it has is hidden or impossible to remove.
    final tagNames = <String>[
      for (final tag in savedTags) tag.name,
      for (final tag in _selectedTags)
        if (!savedTags.any(
          (s) => s.name.toLowerCase() == tag.name.toLowerCase(),
        ))
          tag.name,
    ];
    final categoriesAsync = ref.watch(
      _type == 'income' ? incomeCategoriesProvider : expenseCategoriesProvider,
    );
    final rules = ref.watch(categoryRulesProvider).value ?? const [];

    return Scaffold(
      appBar: AppBar(
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.pop(context),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: surfaceColor,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.2 : 0.05,
                      ),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Icon(Icons.close, size: 20, color: inkColor),
              ),
            ),
          ),
        ),
        title: Text(
          widget.editTransaction != null
              ? 'Edit Transaction'
              : 'New transaction',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: inkColor,
          ),
        ),
        centerTitle: false,
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Transaction type
                  SegmentedTabs(
                    options: const ['Expense', 'Income', 'Transfer'],
                    selected: _type[0].toUpperCase() + _type.substring(1),
                    onSelected: (label) {
                      setState(() {
                        _type = label.toLowerCase();
                        _suggestedCategoryName = null;
                      });
                      // Jump to the amount for a fresh entry, but never pull the
                      // keyboard up over a form the user has already started.
                      if (widget.editTransaction == null &&
                          _amountController.text.isEmpty) {
                        _amountFocusNode.requestFocus();
                      }
                    },
                  ),

                  const SizedBox(height: 24),

                  // 1. Amount Field (44px bold, borderless bottom-line style)
                  Text(
                    'Amount',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mutedColor,
                    ),
                  ),
                  TextField(
                    controller: _amountController,
                    focusNode: _amountFocusNode,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: AmountInput.amountFormatters(),
                    textInputAction: TextInputAction.next,
                    style: TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                      color: amountColor,
                    ),
                    // Validate live on every keystroke (typed or pasted) so the
                    // error appears/disappears immediately, not only on Save.
                    onChanged: (val) => setState(
                      () => _amountError = AmountInput.validateAmount(
                        val,
                        allowZero: false,
                      ),
                    ),
                    decoration: InputDecoration(
                      prefixText: '₹',
                      prefixStyle: TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w800,
                        color: amountColor,
                      ),
                      hintText: '0',
                      hintStyle: TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w800,
                        color: mutedColor.withValues(alpha: 0.4),
                      ),
                      filled: false,
                      errorText: _amountError,
                      border: UnderlineInputBorder(
                        borderSide: BorderSide(color: linesColor, width: 3),
                      ),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: linesColor, width: 3),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: p.primary, width: 3),
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    onSubmitted: (_) {
                      FocusScope.of(context)
                          .requestFocus(_descriptionFocusNode);
                    },
                  ),

                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final addAmount in const [100, 500, 1000, 2000])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                AppHaptics.tap();
                                final current =
                                    double.tryParse(
                                      _amountController.text.trim(),
                                    ) ??
                                    0.0;
                                // Chips must not push the running total past the
                                // cap (they bypass the field's formatters).
                                final updated = (current + addAmount).clamp(
                                  0.0,
                                  kMaxAmount,
                                );
                                _amountController.text = updated
                                    .toStringAsFixed(
                                      updated.truncateToDouble() == updated
                                          ? 0
                                          : 2,
                                    );
                                if (_amountError != null) {
                                  setState(() => _amountError = null);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: p.surface2,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: p.border),
                                ),
                                child: Text(
                                  '+₹$addAmount',
                                  style: AppText.caption(p.primary)
                                      .copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            AppHaptics.tap();
                            _amountController.clear();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface2,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.border),
                            ),
                            child: Text(
                              'Clear',
                              style: AppText.caption(p.muted)
                                  .copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // 2. What's it for? / From
                  categoriesAsync.when(
                    data: (categories) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _type == 'transfer'
                                ? 'From'
                                : _type == 'income'
                                ? 'Description'
                                : "What's it for?",
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: mutedColor,
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (_type == 'transfer')
                            _buildAccountDropdown(
                              value: _effectiveAccount(accounts),
                              accounts: accounts,
                              onChanged: (acc) =>
                                  setState(() => _selectedAccount = acc),
                            )
                          else ...[
                            TextField(
                              controller: _descriptionController,
                              focusNode: _descriptionFocusNode,
                              textInputAction: TextInputAction.next,
                              maxLength: 60,
                              inputFormatters: [
                                LengthLimitingTextInputFormatter(60),
                              ],
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: inkColor,
                              ),
                              decoration: appFieldDecoration(
                                p,
                                hint: _type == 'income'
                                    ? 'Salary, freelance…'
                                    : 'Momos, charger, pen…',
                              ).copyWith(errorText: _descriptionError),
                              onChanged: (val) {
                                // Live: flag an emptied/blank field right away.
                                final err = val.trim().isEmpty
                                    ? 'Enter a value.'
                                    : null;
                                if (err != _descriptionError) {
                                  setState(() => _descriptionError = err);
                                }
                                _onDescriptionChanged(val, categories, rules);
                              },
                            ),
                            if (_suggestedCategoryName != null &&
                                _type == 'expense')
                              Padding(
                                padding: const EdgeInsets.only(top: 6, left: 4),
                                child: Text(
                                  '✨ Suggested: $_suggestedCategoryName · tap category to change',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: p.primary,
                                  ),
                                ),
                              ),
                          ],

                          const SizedBox(height: 18),

                          // 3. Category / To
                          if (_type == 'transfer') ...[
                            Text(
                              'To',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: mutedColor,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _buildAccountDropdown(
                              value: _effectiveDestination(accounts),
                              accounts: accounts,
                              onChanged: (acc) => setState(
                                () => _selectedDestinationAccount = acc,
                              ),
                            ),
                          ] else ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  _isSplit ? 'Category splits' : 'Category',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: mutedColor,
                                  ),
                                ),
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => _toggleSplit(categories),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _isSplit
                                              ? Icons
                                                    .check_circle_outline_rounded
                                              : Icons.call_split_rounded,
                                          size: 14,
                                          color: p.primary,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _isSplit
                                              ? 'Single category'
                                              : 'Split categories',
                                          style: AppText.caption(p.primary)
                                              .copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (_isSplit)
                              _buildSplitSection(p, categories)
                            else ...[
                              if (categories.isEmpty)
                                Text(
                                  'No categories available.',
                                  style: TextStyle(color: mutedColor),
                                )
                              else ...[
                                // Quick Category Selector Grid (1-tap selection)
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final cat in categories.take(6))
                                      InkWell(
                                        borderRadius: BorderRadius.circular(14),
                                        onTap: () {
                                          AppHaptics.select();
                                          setState(() {
                                            _selectedCategory = cat;
                                            _suggestedCategoryName = null;
                                            _userPickedCategory = true;
                                          });
                                        },
                                        child: AnimatedContainer(
                                          duration: AppMotion.fast,
                                          curve: AppMotion.standard,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color:
                                                _effectiveCategory(categories)
                                                        ?.id ==
                                                    cat.id
                                                ? p.primary
                                                : p.surface,
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                            border: Border.all(
                                              color:
                                                  _effectiveCategory(categories)
                                                          ?.id ==
                                                      cat.id
                                                  ? p.primary
                                                  : p.border,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                AppColors.getCategoryEmoji(
                                                  cat.name,
                                                ),
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                cat.name,
                                                style:
                                                    AppText.caption(
                                                      _effectiveCategory(
                                                                categories,
                                                              )?.id ==
                                                              cat.id
                                                          ? p.onPrimary
                                                          : p.ink,
                                                    ).copyWith(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                AppDropdown<CategoryModel>(
                                  hint: 'Uncategorized',
                                  sheetTitle: 'Category',
                                  value: _effectiveCategory(categories),
                                  items: categories,
                                  keyOf: (c) => c.id,
                                  labelOf: (c) => c.name,
                                  emojiOf: (c) =>
                                      AppColors.getCategoryEmoji(c.name),
                                  onChanged: (c) => setState(() {
                                    _selectedCategory = c;
                                    _suggestedCategoryName = null;
                                    _userPickedCategory = true;
                                  }),
                                ),
                              ],
                            ],
                          ],
                        ],
                      );
                    },
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Text('Error: $e'),
                  ),

                  const SizedBox(height: 18),

                  // 5. Date
                  Text(
                    'Date',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mutedColor,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            AppHaptics.tap();
                            setState(() => _selectedDate = DateTime.now());
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            decoration: BoxDecoration(
                              color:
                                  DateUtils.isSameDay(
                                    _selectedDate,
                                    DateTime.now(),
                                  )
                                  ? p.primarySoft
                                  : p.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    DateUtils.isSameDay(
                                      _selectedDate,
                                      DateTime.now(),
                                    )
                                    ? p.primary
                                    : p.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Today',
                              style: AppText.caption(
                                DateUtils.isSameDay(
                                      _selectedDate,
                                      DateTime.now(),
                                    )
                                    ? p.primary
                                    : p.ink,
                              ).copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            AppHaptics.tap();
                            setState(
                              () => _selectedDate = DateTime.now().subtract(
                                const Duration(days: 1),
                              ),
                            );
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            decoration: BoxDecoration(
                              color:
                                  DateUtils.isSameDay(
                                    _selectedDate,
                                    DateTime.now().subtract(
                                      const Duration(days: 1),
                                    ),
                                  )
                                  ? p.primarySoft
                                  : p.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    DateUtils.isSameDay(
                                      _selectedDate,
                                      DateTime.now().subtract(
                                        const Duration(days: 1),
                                      ),
                                    )
                                    ? p.primary
                                    : p.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Yesterday',
                              style: AppText.caption(
                                DateUtils.isSameDay(
                                      _selectedDate,
                                      DateTime.now().subtract(
                                        const Duration(days: 1),
                                      ),
                                    )
                                    ? p.primary
                                    : p.ink,
                              ).copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () async {
                            AppHaptics.tap();
                            dismissKeyboard();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _selectedDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now(),
                            );
                            if (picked != null) {
                              setState(() => _selectedDate = picked);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            decoration: BoxDecoration(
                              color:
                                  (!DateUtils.isSameDay(
                                        _selectedDate,
                                        DateTime.now(),
                                      ) &&
                                      !DateUtils.isSameDay(
                                        _selectedDate,
                                        DateTime.now().subtract(
                                          const Duration(days: 1),
                                        ),
                                      ))
                                  ? p.primarySoft
                                  : p.surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    (!DateUtils.isSameDay(
                                          _selectedDate,
                                          DateTime.now(),
                                        ) &&
                                        !DateUtils.isSameDay(
                                          _selectedDate,
                                          DateTime.now().subtract(
                                            const Duration(days: 1),
                                          ),
                                        ))
                                    ? p.primary
                                    : p.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.calendar_month_rounded,
                                  size: 14,
                                  color: p.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${_selectedDate.day} ${_getMonthName(_selectedDate.month)}',
                                  style: AppText.caption(p.ink)
                                      .copyWith(fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // 6. Optional details, grouped behind an "Add details"
                  // disclosure. Collapsed by default for new transactions, expanded
                  // when editing. Payment method (+ Account) live here for non-
                  // transfer entries; Note/Tags/Location/Receipt live here for every
                  // type. Collapsing only hides widgets — nothing resets.
                  const SizedBox(height: 18),
                  Pressable(
                    onTap: () =>
                        setState(() => _detailsExpanded = !_detailsExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Text(
                            'Add details',
                            style: AppText.body(p.ink)
                                .copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          Icon(
                            _detailsExpanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 20,
                            color: p.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  AnimatedSize(
                    duration: AppMotion.fast,
                    curve: AppMotion.enter,
                    alignment: Alignment.topCenter,
                    child: _detailsExpanded
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Payment method (if not transfer)
                              if (_type != 'transfer') ...[
                                const SizedBox(height: 18),
                                Text(
                                  'Payment method',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: mutedColor,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                SegmentedTabs(
                                  options: const ['UPI', 'Cash', 'Debit Card'],
                                  selected: _selectedPaymentMethod,
                                  onSelected: (method) => setState(
                                    () => _selectedPaymentMethod = method,
                                  ),
                                ),

                                // Account field (hidden if Cash is selected, matching HTML: $('#acf').style.display=APM==='Cash'?'none':'')
                                if (_selectedPaymentMethod != 'Cash') ...[
                                  const SizedBox(height: 18),
                                  Text(
                                    'Account',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: mutedColor,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  _buildAccountDropdown(
                                    value: _effectiveAccount(accounts),
                                    accounts: accounts,
                                    onChanged: (acc) =>
                                        setState(() => _selectedAccount = acc),
                                  ),
                                ],
                              ],

                              const SizedBox(height: 18),
                              Text(
                                'Note',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: mutedColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _noteController,
                                maxLength: 500,
                                maxLines: null,
                                inputFormatters: [
                                  LengthLimitingTextInputFormatter(500),
                                ],
                                style: TextStyle(fontSize: 15, color: inkColor),
                                decoration: appFieldDecoration(
                                  p,
                                  hint: 'Optional',
                                ),
                              ),

                              const SizedBox(height: 18),
                              Text(
                                'Tags',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: mutedColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              MultiSelectField(
                                hint: 'Select tags',
                                sheetTitle: 'Tags',
                                emptyMessage:
                                    'No tags yet. Add some in Settings → Tags.',
                                options: tagNames,
                                selected: [
                                  for (final name in tagNames)
                                    if (_hasTag(name)) name,
                                ],
                                onChanged: (names) =>
                                    _setTags(names, savedTags),
                              ),

                              const SizedBox(height: 18),
                              Text(
                                'Location',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: mutedColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: surfaceColor,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: linesColor),
                                ),
                                child: Row(
                                  children: [
                                    const Text(
                                      '📍',
                                      style: TextStyle(fontSize: 18),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        _locationResult?.locationName ?? 'Captured automatically when you save',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: _locationResult != null
                                              ? inkColor
                                              : mutedColor,
                                          fontWeight: _locationResult != null
                                              ? FontWeight.w600
                                              : FontWeight.normal,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 18),
                              Text(
                                'Receipt',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: mutedColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  ..._receipts.map((rcpt) {
                                    return Stack(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          child: ReceiptImage(
                                            storedPath: rcpt.thumbnailPath,
                                            width: 68,
                                            height: 68,
                                            decodeWidth: 68,
                                          ),
                                        ),
                                        Positioned(
                                          right: 4,
                                          top: 4,
                                          child: GestureDetector(
                                            onTap: () => setState(
                                              () => _receipts.remove(rcpt),
                                            ),
                                            child: Container(
                                              padding: const EdgeInsets.all(3),
                                              decoration: const BoxDecoration(
                                                color: Colors.black54,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.close,
                                                size: 12,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    );
                                  }),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () =>
                                        _showReceiptSourceSheet(context),
                                    child: Container(
                                      width: 68,
                                      height: 68,
                                      decoration: BoxDecoration(
                                        color: surfaceColor,
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: linesColor,
                                          style: BorderStyle.solid,
                                          width: 2,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.add,
                                        size: 26,
                                        color: mutedColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          )
                        : const SizedBox(width: double.infinity),
                  ),

                  const SizedBox(height: 32),

                  // Save Button
                  PrimaryButton(
                    label: widget.editTransaction != null
                        ? 'Save changes'
                        : 'Save $_type',
                    loading: _isSaving,
                    onPressed: _saveTransaction,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The account a brand-new expense should start on: the primary account, if
  /// one is set. `null` means "no primary account, keep the usual behaviour".
  ///
  /// Deliberately not used for transfers (the source/destination must be
  /// chosen), income, Cash (no account involved) or when editing an existing
  /// transaction (which must keep its own account).
  AccountModel? _primaryDefault(List<AccountModel> accounts) {
    if (widget.editTransaction != null ||
        _type != 'expense' ||
        _selectedPaymentMethod == 'Cash') {
      return null;
    }
    for (final account in accounts) {
      if (account.isPrimary) return account;
    }
    return null;
  }

  AccountModel? _accountById(List<AccountModel> accounts, String? id) {
    if (id == null) return null;
    for (final account in accounts) {
      if (account.id == id) return account;
    }
    return null;
  }

  /// The account the screen shows AND the one that gets saved, so the two can
  /// never disagree. Order: what the user picked; when editing, the
  /// transaction's own account (`null` if that account was removed); primary
  /// account (new expense only); default UPI account; first account.
  AccountModel? _effectiveAccount(List<AccountModel> accounts) {
    final picked = _accountById(accounts, _selectedAccount?.id);
    if (picked != null) return picked;
    final original = widget.editTransaction;
    if (original != null) return _accountById(accounts, original.accountId);
    if (accounts.isEmpty) return null;
    final prefilled = _accountById(accounts, _prefillAccountId);
    if (prefilled != null) return prefilled;
    return _primaryDefault(accounts) ??
        _accountById(accounts, ref.read(defaultUpiAccountProvider)) ??
        accounts.first;
  }

  /// Transfer destination, resolved the same way as [_effectiveAccount]. New
  /// transfers default to the first account that is not the source.
  AccountModel? _effectiveDestination(List<AccountModel> accounts) {
    final picked = _accountById(accounts, _selectedDestinationAccount?.id);
    if (picked != null) return picked;
    final original = widget.editTransaction;
    if (original != null && original.isTransfer) {
      return _accountById(accounts, original.destinationAccountId);
    }
    if (accounts.isEmpty) return null;
    final sourceId = _effectiveAccount(accounts)?.id;
    for (final account in accounts) {
      if (account.id != sourceId) return account;
    }
    return accounts.first;
  }

  /// Category shown and saved. When editing a transaction of the same type it
  /// is the transaction's own category (`null` if it had none), so saving
  /// without touching the dropdown no longer wipes or swaps it.
  CategoryModel? _effectiveCategory(List<CategoryModel> categories) {
    for (final category in categories) {
      if (category.id == _selectedCategory?.id) return category;
    }
    final original = widget.editTransaction;
    if (original != null && original.type.toLowerCase() == _type) {
      for (final category in categories) {
        if (category.id == original.categoryId) return category;
      }
      return null;
    }
    return categories.isEmpty ? null : categories.first;
  }

  bool _hasTag(String name) =>
      _selectedTags.any((t) => t.name.toLowerCase() == name.toLowerCase());

  /// Applies the chosen tag names. Tags the transaction already has keep
  /// their identity, a saved tag is reused (same id), and unknown names become
  /// new tags.
  void _setTags(List<String> names, List<TagModel> saved) {
    TagModel? find(Iterable<TagModel> tags, String lower) =>
        tags.where((t) => t.name.toLowerCase() == lower).firstOrNull;

    setState(() {
      final next = <TagModel>[
        for (final name in names)
          find(_selectedTags, name.toLowerCase()) ??
              find(saved, name.toLowerCase()) ??
              TagModel(id: _uuid.v4(), name: name),
      ];
      _selectedTags
        ..clear()
        ..addAll(next);
    });
  }

  Widget _buildAccountDropdown({
    required AccountModel? value,
    required List<AccountModel> accounts,
    required ValueChanged<AccountModel?> onChanged,
  }) {
    return AppDropdown<AccountModel>(
      // `value` is null only when editing a transaction whose account was
      // removed.
      hint: 'Account removed - pick one',
      emptyMessage: 'No accounts created.',
      sheetTitle: 'Account',
      value: value,
      items: accounts,
      keyOf: (a) => a.id,
      labelOf: (a) => a.name,
      subtitleOf: (a) => CurrencyFormatter.format(a.currentBalance),
      emojiOf: (a) => a.isPrimary ? '⭐' : '🏦',
      onChanged: onChanged,
    );
  }

  void _showReceiptSourceSheet(BuildContext context) {
    AppBottomSheet.show<void>(
      context,
      title: 'Attach receipt',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.camera_alt_rounded, color: ctx.palette.primary),
            title: const Text('Take photo'),
            onTap: () {
              Navigator.pop(ctx);
              _pickReceipt(ImageSource.camera);
            },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.photo_library_rounded,
              color: ctx.palette.primary,
            ),
            title: const Text('Choose from gallery'),
            onTap: () {
              Navigator.pop(ctx);
              _pickReceipt(ImageSource.gallery);
            },
          ),
        ],
      ),
    );
  }

  String _getMonthName(int month) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return months[month - 1];
  }

  Widget _buildSplitSection(AppPalette p, List<CategoryModel> categories) {
    // Match any unresolved categories for edit mode
    for (final item in _splitItems) {
      if (item.category == null && item.categoryId != null) {
        for (final c in categories) {
          if (c.id == item.categoryId) {
            item.category = c;
            break;
          }
        }
      }
    }

    final currentTotal = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final totalAllocated = _splitItems.fold(
      0.0,
      (sum, item) => sum + item.amount,
    );
    final diff = (currentTotal - totalAllocated).abs();
    final isBalanced = currentTotal > 0 && diff < 0.01;
    final isOver = totalAllocated > currentTotal + 0.01;

    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Allocated: ${CurrencyFormatter.format(totalAllocated)} / ${CurrencyFormatter.format(currentTotal)}',
                      style: AppText.caption(p.ink)
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isBalanced
                          ? '✓ Fully allocated'
                          : isOver
                          ? 'Exceeds total by ₹${(totalAllocated - currentTotal).toStringAsFixed(2)}'
                          : '₹${(currentTotal - totalAllocated).toStringAsFixed(2)} unallocated',
                      style: AppText.caption(
                        isBalanced
                            ? p.income
                            : isOver
                            ? p.expense
                            : p.primary,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _splitEqually,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: Text(
                    'Split equally',
                    style: AppText.caption(p.ink)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < _splitItems.length; i++)
            _buildSplitRow(p, categories, i),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _addSplitItem(categories),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, size: 16, color: p.primary),
                      const SizedBox(width: 4),
                      Text(
                        'Add another category',
                        style: AppText.caption(p.primary)
                            .copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_splitError != null) ...[
            const SizedBox(height: 6),
            Text(
              _splitError!,
              style: AppText.caption(p.expense)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSplitRow(
    AppPalette p,
    List<CategoryModel> categories,
    int index,
  ) {
    final item = _splitItems[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surface2.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: p.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Split ${index + 1}',
                  style: AppText.caption(p.primary)
                      .copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppDropdown<CategoryModel>(
                  hint: 'Select category',
                  sheetTitle: 'Category for split ${index + 1}',
                  value: item.category,
                  items: categories,
                  keyOf: (c) => c.id,
                  labelOf: (c) => c.name,
                  emojiOf: (c) => AppColors.getCategoryEmoji(c.name),
                  onChanged: (c) {
                    setState(() {
                      item.category = c;
                      item.categoryId = c.id;
                      _splitError = null;
                    });
                  },
                ),
              ),
              if (_splitItems.length > 2)
                IconButton(
                  icon: Icon(
                    Icons.remove_circle_outline_rounded,
                    color: p.expense,
                    size: 20,
                  ),
                  onPressed: () => _removeSplitItem(index),
                  tooltip: 'Remove split',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 4,
                child: TextField(
                  controller: item.amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: AmountInput.amountFormatters(),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: p.ink,
                  ),
                  onChanged: (_) {
                    setState(() => _splitError = null);
                  },
                  decoration: appFieldDecoration(p, hint: 'Amount').copyWith(
                    prefixText: '₹ ',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 5,
                child: TextField(
                  controller: item.noteController,
                  maxLength: 40,
                  style: TextStyle(fontSize: 13, color: p.ink),
                  decoration: appFieldDecoration(p, hint: 'Note (optional)')
                      .copyWith(
                        counterText: '',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
