import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/navigation/app_routes.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/models/receipt_model.dart';
import '../providers/transaction_providers.dart';
import '../screens/transactions/transaction_detail_screen.dart';
import 'receipt_image.dart';

/// Full-screen, pinch-to-zoom receipt photo viewer with integrated linked
/// expense navigation. Shared by the receipt gallery and the transaction
/// detail page.
class ReceiptViewer extends ConsumerWidget {
  final ReceiptModel receipt;

  const ReceiptViewer({super.key, required this.receipt});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final txAsync = ref.watch(transactionDetailProvider(receipt.transactionId));

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          DateFormat('d MMM yyyy, h:mm a').format(receipt.createdAt),
          style: const TextStyle(fontSize: 16),
        ),
      ),
      body: Stack(
        children: [
          // Center Receipt Image with Zoom
          Positioned.fill(
            child: Center(
              child: Hero(
                tag: 'receipt-${receipt.id}',
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: ReceiptImage(
                    storedPath: receipt.filePath,
                    fit: BoxFit.contain,
                    iconColor: Colors.white54,
                  ),
                ),
              ),
            ),
          ),
          // Bottom Linked Expense Overlay
          Positioned(
            left: AppSpacing.lg,
            right: AppSpacing.lg,
            bottom: AppSpacing.lg,
            child: SafeArea(
              child: txAsync.when(
                loading: () => Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                error: (_, __) => _buildNoExpenseCard(),
                data: (tx) {
                  if (tx == null) {
                    return _buildNoExpenseCard();
                  }
                  return _buildLinkedExpenseCard(context, p, tx);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoExpenseCard() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        children: [
          const Icon(Icons.receipt_long_outlined, color: Colors.white70),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              'No linked expense',
              style: AppText.body(Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinkedExpenseCard(
    BuildContext context,
    AppPalette p,
    dynamic tx,
  ) {
    final amountFormatted = CurrencyFormatter.format(tx.amount);
    final categoryName = tx.categoryName ?? (tx.isIncome ? 'Income' : 'Expense');
    final dateFormatted = DateFormat('d MMM yyyy').format(tx.date);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tx.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.bodyStrong(Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$categoryName · $dateFormatted',
                      style: AppText.caption(Colors.white60),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                amountFormatted,
                style: AppText.bodyStrong(
                  tx.isIncome ? Colors.greenAccent : Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                AppRoutes.push(
                  context,
                  TransactionDetailScreen(transactionId: tx.id),
                );
              },
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: const Text('View Linked Expense'),
              style: ElevatedButton.styleFrom(
                backgroundColor: p.primary,
                foregroundColor: p.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
