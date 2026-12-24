import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/constants/app_colors.dart';
import '../../core/navigation/app_routes.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/models/receipt_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/settings_providers.dart';
import '../providers/transaction_providers.dart';
import '../screens/transactions/transaction_detail_screen.dart';
import 'app_card.dart';
import 'primary_button.dart';
import 'receipt_image.dart';
import 'section_header.dart';

/// Receipt viewer that displays the complete receipt above without any overlay
/// obstruction, preserving its natural aspect ratio with pinch-to-zoom and
/// scroll support, and renders a clearly separated "Linked expense" section
/// below it.
class ReceiptViewer extends ConsumerStatefulWidget {
  final ReceiptModel receipt;

  const ReceiptViewer({super.key, required this.receipt});

  @override
  ConsumerState<ReceiptViewer> createState() => _ReceiptViewerState();
}

class _ReceiptViewerState extends ConsumerState<ReceiptViewer> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _linkedSectionKey = GlobalKey();
  final TransformationController _transformController =
      TransformationController();
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _transformController.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final scale = _transformController.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.05;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  void _scrollToLinkedExpense() {
    final targetContext = _linkedSectionKey.currentContext;
    if (targetContext == null) return;
    Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  void _openFullScreenZoom(BuildContext context) {
    AppRoutes.push(context, _FullScreenReceiptZoom(receipt: widget.receipt));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isMasked = ref.watch(privacyModeProvider);
    final txAsync = ref.watch(
      transactionDetailProvider(widget.receipt.transactionId),
    );
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: p.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Receipt', style: AppText.title(p.ink)),
            Text(
              DateFormat('d MMM yyyy, h:mm a').format(widget.receipt.createdAt),
              style: AppText.caption(p.muted),
            ),
          ],
        ),
        actions: [
          if (_isZoomed)
            IconButton(
              tooltip: 'Reset zoom',
              icon: const Icon(Icons.zoom_out_map_rounded),
              onPressed: _resetZoom,
            ),
          IconButton(
            tooltip: 'Full screen zoom',
            icon: const Icon(Icons.fullscreen_rounded),
            onPressed: () => _openFullScreenZoom(context),
          ),
          IconButton(
            tooltip: 'Jump to linked expense',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: _scrollToLinkedExpense,
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: SingleChildScrollView(
            controller: _scrollController,
            physics: _isZoomed
                ? const NeverScrollableScrollPhysics()
                : const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              bottomPadding + 28,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── Top section: complete receipt, never obscured ──────────
                Container(
                  decoration: BoxDecoration(
                    color: p.isDark ? Colors.black : p.surface2,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: p.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      GestureDetector(
                        onDoubleTap: () {
                          if (_isZoomed) {
                            _resetZoom();
                          } else {
                            _openFullScreenZoom(context);
                          }
                        },
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: 240,
                            maxWidth: double.infinity,
                          ),
                          child: Hero(
                            tag: 'receipt-${widget.receipt.id}',
                            child: InteractiveViewer(
                              transformationController: _transformController,
                              minScale: 1,
                              maxScale: 5,
                              panEnabled: _isZoomed,
                              child: SizedBox(
                                width: double.infinity,
                                child: ReceiptImage(
                                  storedPath: widget.receipt.filePath,
                                  fit: BoxFit.contain,
                                  decodeWidth:
                                      MediaQuery.sizeOf(context).width * 2,
                                  iconColor: p.muted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.pinch_rounded, size: 14, color: p.muted),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Pinch to zoom · Double-tap for full screen',
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: AppText.caption(p.muted),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 24),
                Divider(color: p.border, height: 1),
                const SizedBox(height: 20),

                // ── Bottom section: clearly separated Linked expense ───────
                KeyedSubtree(
                  key: _linkedSectionKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionHeader(title: 'Linked expense'),
                      txAsync.when(
                        loading: () => const AppCard(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                        error: (_, __) => _MissingExpenseCard(
                          message:
                              'Could not load the linked expense right now.',
                        ),
                        data: (tx) {
                          if (tx == null) {
                            return const _MissingExpenseCard(
                              message:
                                  'No linked expense found. The associated '
                                  'transaction may have been deleted.',
                            );
                          }
                          return _LinkedExpenseCard(tx: tx, isMasked: isMasked);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FullScreenReceiptZoom extends StatelessWidget {
  final ReceiptModel receipt;

  const _FullScreenReceiptZoom({required this.receipt});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          DateFormat('d MMM yyyy, h:mm a').format(receipt.createdAt),
          style: const TextStyle(fontSize: 15, color: Colors.white),
        ),
      ),
      body: SafeArea(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 6,
          child: SizedBox.expand(
            child: ReceiptImage(
              storedPath: receipt.filePath,
              fit: BoxFit.contain,
              decodeWidth: MediaQuery.sizeOf(context).width * 2,
              iconColor: Colors.white54,
            ),
          ),
        ),
      ),
    );
  }
}

class _MissingExpenseCard extends StatelessWidget {
  final String message;

  const _MissingExpenseCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.receipt_long_outlined, color: p.muted, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(message, style: AppText.body(p.muted))),
        ],
      ),
    );
  }
}

class _LinkedExpenseCard extends StatelessWidget {
  final TransactionModel tx;
  final bool isMasked;

  const _LinkedExpenseCard({required this.tx, required this.isMasked});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final categoryName =
        tx.categoryName ??
        (tx.isTransfer ? 'Transfer' : (tx.isIncome ? 'Income' : 'General'));
    final prefix = tx.isIncome ? '+' : (tx.isTransfer ? '' : '−');
    final amountColor = tx.isTransfer
        ? p.ink
        : p.amount(isIncome: tx.isIncome, isExpense: tx.isExpense);
    final amountFormatted = isMasked
        ? '••••••'
        : '$prefix${CurrencyFormatter.format(tx.amount)}';

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Text(
                  AppColors.getCategoryEmoji(categoryName),
                  style: const TextStyle(fontSize: 20),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx.description,
                      softWrap: true,
                      style: AppText.bodyStrong(p.ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      DateFormat('d MMM yyyy').format(tx.date),
                      style: AppText.caption(p.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      amountFormatted,
                      maxLines: 1,
                      style: AppText.amount(amountColor, size: 17),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: p.border, height: 1),
          const SizedBox(height: 10),
          _DetailRow(label: 'Category', value: categoryName),
          _DetailRow(
            label: tx.isTransfer ? 'From account' : 'Account',
            value: tx.accountName ?? tx.accountId,
          ),
          if (tx.isTransfer && tx.destinationAccountName != null)
            _DetailRow(label: 'To account', value: tx.destinationAccountName!),
          _DetailRow(label: 'Payment method', value: tx.paymentMethod),
          if (tx.note != null && tx.note!.trim().isNotEmpty)
            _DetailRow(label: 'Note', value: tx.note!.trim()),
          const SizedBox(height: 14),
          PrimaryButton(
            label: 'View transaction',
            icon: Icons.open_in_new_rounded,
            onPressed: () => AppRoutes.push(
              context,
              TransactionDetailScreen(transactionId: tx.id),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 104, maxWidth: 132),
            child: Text(label, style: AppText.caption(p.muted)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: AppText.body(p.ink),
            ),
          ),
        ],
      ),
    );
  }
}
