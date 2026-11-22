import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../domain/tiffin/bulk_skip_planner.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/validators.dart';
import '../../widgets/app_sheets.dart';

typedef BulkPreviewCallback =
    Future<BulkPlan> Function(String start, String end, BulkScope scope);

typedef BulkConfirmCallback =
    Future<void> Function({
      required BulkPlan plan,
      required bool overwriteTaken,
      required String start,
      required String end,
      required BulkScope scope,
      String? reason,
    });

typedef BulkSlot = ({String key, String name});

class BulkSkipSheet {
  BulkSkipSheet._();

  static Future<void> show(
    BuildContext context, {
    required List<BulkSlot> slots,
    required String initialStart,
    required String initialEnd,
    required BulkPreviewCallback onPreview,
    required BulkConfirmCallback onConfirm,
  }) {
    return AppBottomSheet.show<void>(
      context,
      title: 'Travel & Bulk Skip Meals',
      builder: (_) => BulkSkipContent(
        slots: slots,
        initialStart: initialStart,
        initialEnd: initialEnd,
        onPreview: onPreview,
        onConfirm: onConfirm,
      ),
    );
  }
}

class BulkSkipContent extends StatefulWidget {
  const BulkSkipContent({
    super.key,
    required this.slots,
    required this.initialStart,
    required this.initialEnd,
    required this.onPreview,
    required this.onConfirm,
  });

  final List<BulkSlot> slots;
  final String initialStart, initialEnd;
  final BulkPreviewCallback onPreview;
  final BulkConfirmCallback onConfirm;

  @override
  State<BulkSkipContent> createState() => _BulkSkipContentState();
}

class _BulkSkipContentState extends State<BulkSkipContent> {
  late String _start = widget.initialStart;
  late String _end = widget.initialEnd;
  final Set<String> _slots = {};
  final _reason = TextEditingController();
  bool _overwrite = false;
  bool _busy = false;
  BulkPlan? _plan;
  String? _previewError;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  BulkScope get _scope => _slots.isEmpty
      ? const BulkScope(type: BulkScopeType.all)
      : BulkScope(type: BulkScopeType.slots, slotKeys: Set.of(_slots));

  String? get _rangeError => validateBulkRange(_start, _end);
  String? get _reasonError => validateReason(_reason.text);

  Future<void> _refresh() async {
    final seq = ++_seq;
    if (_rangeError != null) {
      setState(() {
        _plan = null;
        _previewError = null;
      });
      return;
    }
    try {
      final plan = await widget.onPreview(_start, _end, _scope);
      if (!mounted || seq != _seq) return;
      setState(() {
        _plan = plan;
        _previewError = null;
        if (plan.takenToOverwrite.isEmpty) _overwrite = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _plan = null;
        _previewError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _pick(bool isStart) async {
    final current = parseIsoDate(isStart ? _start : _end);
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(current.year, current.month, current.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() => isStart ? _start = isoDate(picked) : _end = isoDate(picked));
    _refresh();
  }

  void _toggleSlot(String key, bool on) {
    setState(() => on ? _slots.add(key) : _slots.remove(key));
    _refresh();
  }

  bool get _canConfirm =>
      !_busy &&
      _rangeError == null &&
      _reasonError == null &&
      _plan != null &&
      (_plan!.affected - (_overwrite ? 0 : _plan!.takenToOverwrite.length)) > 0;

  Future<void> _confirm() async {
    final plan = _plan!;
    setState(() => _busy = true);
    try {
      final reason = _reason.text.trim();
      await widget.onConfirm(
        plan: plan,
        overwriteTaken: _overwrite,
        start: _start,
        end: _end,
        scope: _scope,
        reason: reason.isEmpty ? null : reason,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rangeError = _rangeError;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return SafeArea(
      top: false,
      bottom: true,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          0,
          0,
          0,
          math.max(bottomInset, 16.0) + AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('tiffin-bulk-start'),
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    onPressed: () => _pick(true),
                    label: Text('From $_start'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('tiffin-bulk-end'),
                    icon: const Icon(Icons.event_rounded, size: 16),
                    onPressed: () => _pick(false),
                    label: Text('To $_end'),
                  ),
                ),
              ],
            ),
            if (rangeError != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  rangeError,
                  key: const ValueKey('tiffin-bulk-range-error'),
                  style: AppText.caption(p.expense),
                ),
              ),
            const SizedBox(height: AppSpacing.md),

            Text('Meals to Skip', style: AppText.caption(p.muted)),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                ChoiceChip(
                  key: const ValueKey('tiffin-bulk-scope-all'),
                  label: Text(
                    'All meals',
                    style: TextStyle(
                      color: _slots.isEmpty ? p.onPrimary : p.ink,
                      fontWeight: _slots.isEmpty ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  selected: _slots.isEmpty,
                  selectedColor: p.primary,
                  backgroundColor: p.surface2,
                  checkmarkColor: p.onPrimary,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(_slots.clear);
                    _refresh();
                  },
                ),
                for (final s in widget.slots)
                  FilterChip(
                    key: ValueKey('tiffin-bulk-scope-${s.key}'),
                    label: Text(
                      s.name,
                      style: TextStyle(
                        color: _slots.contains(s.key) ? p.onPrimary : p.ink,
                        fontWeight: _slots.contains(s.key) ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    selected: _slots.contains(s.key),
                    selectedColor: p.primary,
                    backgroundColor: p.surface2,
                    checkmarkColor: p.onPrimary,
                    showCheckmark: false,
                    onSelected: (on) => _toggleSlot(s.key, on),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),

            TextField(
              key: const ValueKey('tiffin-bulk-reason'),
              controller: _reason,
              maxLength: maxReasonLength,
              decoration: InputDecoration(
                labelText: 'Reason (e.g. Hometown trip)',
                hintText: 'Optional notes for this bulk skip',
                errorText: _reasonError,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),

            _preview(p),
            const SizedBox(height: AppSpacing.lg),

            FilledButton(
              key: const ValueKey('tiffin-bulk-confirm'),
              onPressed: _canConfirm ? _confirm : null,
              child: const Text('Skip meals'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _preview(AppPalette p) {
    if (_previewError != null) {
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: p.expense.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Text(
          _previewError!,
          key: const ValueKey('tiffin-bulk-preview-error'),
          style: AppText.body(p.expense),
        ),
      );
    }
    final plan = _plan;
    if (plan == null) return const SizedBox.shrink();
    final taken = plan.takenToOverwrite.length;
    final days = daysBetween(_start, _end) + 1;
    final outside = plan.datesOutsidePeriods;
    final count = plan.affected - (_overwrite ? 0 : taken);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: p.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: p.primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: p.primary),
              const SizedBox(width: AppSpacing.xs),
              Text(
                'Plan Preview',
                style: AppText.bodyStrong(p.primary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '$_start to $_end ($days days)',
            key: const ValueKey('tiffin-bulk-preview-dates'),
            style: AppText.caption(p.ink),
          ),
          const SizedBox(height: 2),
          Text(
            '$count meal${count == 1 ? '' : 's'} will be skipped',
            key: const ValueKey('tiffin-bulk-preview-count'),
            style: AppText.bodyStrong(p.ink),
          ),
          if (plan.alreadySkipped > 0)
            Text(
              '${plan.alreadySkipped} already skipped',
              style: AppText.caption(p.muted),
            ),
          if (taken > 0) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '$taken Taken meal${taken == 1 ? '' : 's'} will be left unchanged',
              key: const ValueKey('tiffin-bulk-preview-taken'),
              style: AppText.caption(p.secondary),
            ),
            CheckboxListTile(
              key: const ValueKey('tiffin-bulk-overwrite'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _overwrite,
              title: Text(
                'Also skip these $taken taken meals',
                style: AppText.caption(p.ink),
              ),
              onChanged: _busy ? null : (v) => setState(() => _overwrite = v!),
            ),
          ],
          if (outside.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                '${outside.length} date${outside.length == 1 ? '' : 's'} outside '
                'any subscription: ${outside.join(', ')}',
                key: const ValueKey('tiffin-bulk-preview-outside'),
                style: AppText.caption(p.expense),
              ),
            ),
        ],
      ),
    );
  }
}
