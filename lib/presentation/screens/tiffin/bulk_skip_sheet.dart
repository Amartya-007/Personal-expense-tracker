import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/bulk_skip_planner.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/validators.dart';
import 'tiffin_design.dart';

typedef BulkPreviewCallback = Future<BulkPlan> Function(
  String start,
  String end,
  BulkScope scope,
);

typedef BulkConfirmCallback = Future<void> Function({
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
    return showTiffinSheet<void>(
      context,
      title: 'Skip meals',
      selfScrolling: true,
      bodyBuilder: (_) => BulkSkipContent(
        slots: slots,
        initialStart: initialStart,
        initialEnd: initialEnd,
        onPreview: onPreview,
        onConfirm: onConfirm,
      ),
    );
  }
}

/// Plan-time-away flow: pick dates, pick meals, review the effect, confirm.
/// The scrolling body and the confirm button are separate, so the button is
/// always visible above the keyboard and the system navigation bar.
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
  static final _day = DateFormat('EEE, d MMM');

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

  String _fmtDate(String iso) {
    try {
      return _day.format(parseIsoDate(iso));
    } on FormatException {
      return iso;
    }
  }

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

  Future<void> _pickRange() async {
    DateTime local(String iso) {
      try {
        final d = parseIsoDate(iso);
        return DateTime(d.year, d.month, d.day);
      } on FormatException {
        return DateTime.now();
      }
    }

    final s = local(_start);
    final e = local(_end);
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: s, end: e.isBefore(s) ? s : e),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      helpText: 'Select dates to skip',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _start = isoDate(picked.start);
      _end = isoDate(picked.end);
    });
    _refresh();
  }

  void _quick(int days) {
    setState(() => _end = addDays(_start, days - 1));
    _refresh();
  }

  void _toggleSlot(String key) {
    setState(() => _slots.contains(key) ? _slots.remove(key) : _slots.add(key));
    _refresh();
  }

  int get _count => _plan == null
      ? 0
      : _plan!.affected - (_overwrite ? 0 : _plan!.takenToOverwrite.length);

  bool get _canConfirm =>
      !_busy &&
      _rangeError == null &&
      _reasonError == null &&
      _plan != null &&
      _count > 0;

  Future<void> _confirm() async {
    final plan = _plan!;
    final days = daysBetween(_start, _end) + 1;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Skip $_count meal${_count == 1 ? '' : 's'}?'),
        content: Text(
          '${_fmtDate(_start)} to ${_fmtDate(_end)} ($days day${days == 1 ? '' : 's'}). '
          'You can undo this from the snackbar or from History.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('tiffin-bulk-confirm-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('tiffin-bulk-confirm-yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Skip meals'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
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
    final media = MediaQuery.of(context);
    final footerBottom = media.viewInsets.bottom > 0
        ? 0.0
        : media.viewPadding.bottom;
    final rangeError = _rangeError;
    final days = rangeError == null ? daysBetween(_start, _end) + 1 : 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              TiffinTokens.page,
              4,
              TiffinTokens.page,
              16,
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Pick the days you will be away. Skipped meals do not use credits.',
                  style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
                ),
                const SizedBox(height: 20),
                const TiffinSectionLabel('Dates'),
                Row(
                  children: [
                    Expanded(
                      child: _DateTile(
                        key: const ValueKey('tiffin-bulk-start'),
                        label: 'From',
                        value: _fmtDate(_start),
                        onTap: _busy ? null : _pickRange,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: p.muted,
                      ),
                    ),
                    Expanded(
                      child: _DateTile(
                        key: const ValueKey('tiffin-bulk-end'),
                        label: 'To',
                        value: _fmtDate(_end),
                        onTap: _busy ? null : _pickRange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final n in const [1, 3, 7])
                      _Choice(
                        key: ValueKey('tiffin-bulk-quick-$n'),
                        label: n == 1 ? 'Just this day' : '$n days',
                        selected: days == n,
                        onTap: _busy ? null : () => _quick(n),
                      ),
                  ],
                ),
                if (rangeError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      rangeError,
                      key: const ValueKey('tiffin-bulk-range-error'),
                      style: TextStyle(color: p.expense, fontSize: 13),
                    ),
                  ),
                const SizedBox(height: 20),
                const TiffinSectionLabel('Meals to skip'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Choice(
                      key: const ValueKey('tiffin-bulk-scope-all'),
                      label: 'All meals',
                      selected: _slots.isEmpty,
                      onTap: _busy
                          ? null
                          : () {
                              setState(_slots.clear);
                              _refresh();
                            },
                    ),
                    for (final s in widget.slots)
                      _Choice(
                        key: ValueKey('tiffin-bulk-scope-${s.key}'),
                        label: s.name,
                        selected: _slots.contains(s.key),
                        onTap: _busy ? null : () => _toggleSlot(s.key),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                _preview(p, days),
                const SizedBox(height: 20),
                const TiffinSectionLabel('Reason (optional)'),
                TextField(
                  key: const ValueKey('tiffin-bulk-reason'),
                  controller: _reason,
                  enabled: !_busy,
                  maxLength: maxReasonLength,
                  textInputAction: TextInputAction.done,
                  style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(
                    hintText: 'e.g. Going home',
                    errorText: _reasonError,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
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
            key: const ValueKey('tiffin-bulk-confirm'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _canConfirm ? _confirm : null,
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _plan != null && _count > 0
                        ? 'Skip $_count meal${_count == 1 ? '' : 's'}'
                        : 'Skip meals',
                  ),
          ),
        ),
      ],
    );
  }

  Widget _preview(AppPalette p, int days) {
    Widget body;
    if (_previewError != null) {
      body = Text(
        _previewError!,
        key: const ValueKey('tiffin-bulk-preview-error'),
        style: TextStyle(color: p.expense, fontSize: 14),
      );
    } else if (_plan == null) {
      body = const SizedBox.shrink();
    } else {
      final plan = _plan!;
      final taken = plan.takenToOverwrite.length;
      final outside = plan.datesOutsidePeriods;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$_count meal${_count == 1 ? '' : 's'} will be skipped',
            key: const ValueKey('tiffin-bulk-preview-count'),
            style: TextStyle(
              color: p.ink,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${_fmtDate(_start)} to ${_fmtDate(_end)} · $days day${days == 1 ? '' : 's'}',
            key: const ValueKey('tiffin-bulk-preview-dates'),
            style: TextStyle(color: p.muted, fontSize: 13),
          ),
          if (plan.alreadySkipped > 0)
            _Note(
              icon: Icons.skip_next_rounded,
              text: '${plan.alreadySkipped} already skipped, left as is',
            ),
          if (taken > 0) ...[
            _Note(
              key: const ValueKey('tiffin-bulk-preview-taken'),
              icon: Icons.check_circle_rounded,
              text: _overwrite
                  ? '$taken taken meal${taken == 1 ? '' : 's'} will be skipped and ${taken == 1 ? 'its credit' : 'their credits'} returned'
                  : '$taken Taken meal${taken == 1 ? '' : 's'} will be left unchanged',
            ),
            CheckboxListTile(
              key: const ValueKey('tiffin-bulk-overwrite'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _overwrite,
              title: Text(
                'Also skip these $taken taken meals',
                style: TextStyle(color: p.ink, fontSize: 14),
              ),
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _overwrite = v ?? false),
            ),
          ],
          if (outside.isNotEmpty)
            _Note(
              key: const ValueKey('tiffin-bulk-preview-outside'),
              icon: Icons.event_busy_rounded,
              color: p.expense,
              text:
                  '${outside.length} date${outside.length == 1 ? '' : 's'} outside any subscription: ${outside.join(', ')}',
            ),
        ],
      );
    }
    return AnimatedSize(
      duration: tiffinMotion(context),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: tiffinSurface(p, color: p.surface2),
        child: body,
      ),
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });
  final String label, value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: '$label $value. Change dates',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(TiffinTokens.rControl),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: tiffinSurface(p, radius: TiffinTokens.rControl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: TextStyle(color: p.muted, fontSize: 12)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Selectable pill. Selected = solid brand fill with on-primary text (always
/// readable) plus a check icon, so state never depends on colour alone.
class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = selected ? p.onPrimary : p.ink;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedContainer(
        duration: tiffinMotion(context),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? p.primary : p.surface,
          borderRadius: BorderRadius.circular(TiffinTokens.rControl),
          border: Border.all(color: selected ? p.primary : tiffinHairline(p)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(TiffinTokens.rControl),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TiffinTokens.minTap,
              minWidth: TiffinTokens.minTap,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded, size: 18, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: fg,
                        fontSize: 14,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, required this.text, this.color});
  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final c = color ?? p.muted;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 16, color: c),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: c, fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
