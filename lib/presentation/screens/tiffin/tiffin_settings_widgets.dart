import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../data/repositories/tiffin_repository.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../../domain/tiffin/validators.dart';
import '../../widgets/field_decoration.dart';
import '../../widgets/primary_button.dart';

typedef SaveProviderCallback =
    Future<bool> Function({
      required String name,
      required CreditPolicy policy,
    });
typedef CreatePeriodCallback =
    Future<String?> Function({
      required String start,
      required String end,
      required int allocation,
    });
typedef UpdatePeriodCallback =
    Future<bool> Function(
      String id, {
      String? start,
      String? end,
      int? allocation,
    });
typedef DeletePeriodCallback = Future<bool> Function(String id);
typedef CountEntriesCallback = Future<int> Function(String id);
typedef SaveScheduleCallback =
    Future<bool> Function({
      required String effectiveFrom,
      required Map<int, List<SlotInput>> byWeekday,
    });

const _saveFailed = 'Could not save. Please try again.';
const _weekdayShort = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdayLong = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _fmt(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

Widget _errorText(BuildContext context, String? msg, Key key) => msg == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          msg,
          key: key,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );

Future<String?> _pickDate(BuildContext context, String current) async {
  DateTime initial;
  try {
    final d = parseIsoDate(current);
    initial = DateTime(d.year, d.month, d.day);
  } on FormatException {
    initial = DateTime.now();
  }
  final d = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );
  return d == null ? null : isoDate(d);
}

// ---------------------------------------------------------------- Provider

class TiffinProviderForm extends StatefulWidget {
  const TiffinProviderForm({
    super.key,
    this.initialName = '',
    this.initialPolicy = const CreditPolicy(CreditPolicyType.carryAll),
    required this.onSave,
  });

  final String initialName;
  final CreditPolicy initialPolicy;
  final SaveProviderCallback onSave;

  @override
  State<TiffinProviderForm> createState() => _TiffinProviderFormState();
}

class _TiffinProviderFormState extends State<TiffinProviderForm> {
  late final _name = TextEditingController(text: widget.initialName);
  late final _value = TextEditingController(
    text: widget.initialPolicy.value?.toString() ?? '',
  );
  late CreditPolicyType _type = widget.initialPolicy.type;
  String? _nameError, _policyError, _saveError;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  bool get _needsValue =>
      _type == CreditPolicyType.carryCapped ||
      _type == CreditPolicyType.expireAfterDays;

  static String _label(CreditPolicyType t) => switch (t) {
    CreditPolicyType.carryAll => 'Carry all unused meals',
    CreditPolicyType.carryCapped => 'Carry up to a maximum',
    CreditPolicyType.expireAfterDays => 'Expire after some days',
    CreditPolicyType.noCarry => 'Do not carry forward',
  };

  Future<void> _save() async {
    if (_busy) return;
    final policy = CreditPolicy(
      _type,
      _needsValue ? int.tryParse(_value.text.trim()) : null,
    );
    final nameError = validateProviderName(_name.text);
    final policyError = validatePolicy(policy);
    setState(() {
      _nameError = nameError;
      _policyError = policyError;
      _saveError = null;
    });
    if (nameError != null || policyError != null) return;
    setState(() => _busy = true);
    try {
      final ok = await widget.onSave(name: _name.text.trim(), policy: policy);
      if (!mounted) return;
      setState(() => _saveError = ok ? null : _saveFailed);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saveError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('tiffin-provider-name'),
          controller: _name,
          maxLength: maxProviderNameLength,
          decoration: appFieldDecoration(p, hint: 'Provider name'),
        ),
        _errorText(context, _nameError, const ValueKey('tiffin-provider-name-error')),
        const SizedBox(height: 12),
        DropdownButtonFormField<CreditPolicyType>(
          key: const ValueKey('tiffin-policy-type'),
          initialValue: _type,
          decoration: appFieldDecoration(p),
          items: [
            for (final t in CreditPolicyType.values)
              DropdownMenuItem(value: t, child: Text(_label(t))),
          ],
          onChanged: (t) => setState(() {
            if (t != null) _type = t;
            _policyError = null;
          }),
        ),
        if (_needsValue) ...[
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('tiffin-policy-value'),
            controller: _value,
            keyboardType: TextInputType.number,
            decoration: appFieldDecoration(
              p,
              hint: _type == CreditPolicyType.carryCapped
                  ? 'Maximum meals carried'
                  : 'Days before credits expire',
            ),
          ),
        ],
        _errorText(context, _policyError, const ValueKey('tiffin-policy-error')),
        _errorText(context, _saveError, const ValueKey('tiffin-provider-save-error')),
        const SizedBox(height: 16),
        PrimaryButton(
          key: const ValueKey('tiffin-provider-save'),
          label: 'Save provider',
          loading: _busy,
          onPressed: _busy ? null : _save,
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- Periods

class TiffinPeriodsEditor extends StatelessWidget {
  const TiffinPeriodsEditor({
    super.key,
    required this.periods,
    required this.onCreate,
    required this.onUpdate,
    required this.onDelete,
    required this.onCountEntries,
  });

  final List<Period> periods;
  final CreatePeriodCallback onCreate;
  final UpdatePeriodCallback onUpdate;
  final DeletePeriodCallback onDelete;
  final CountEntriesCallback onCountEntries;

  Future<void> _edit(BuildContext context, Period? existing) =>
      showDialog<void>(
        context: context,
        builder: (_) => _PeriodDialog(
          existing: existing,
          others: periods,
          onSubmit: (s, e, a) async => existing == null
              ? (await onCreate(start: s, end: e, allocation: a)) != null
              : onUpdate(existing.id, start: s, end: e, allocation: a),
        ),
      );

  Future<void> _delete(BuildContext context, Period p) async {
    int count = 0;
    try {
      count = await onCountEntries(p.id);
    } catch (_) {
      count = 0;
    }
    if (!context.mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this period?'),
        content: Text(
          key: const ValueKey('tiffin-period-delete-count'),
          'This also deletes $count meal ${count == 1 ? 'entry' : 'entries'} '
          'in ${p.start} to ${p.end}. This cannot be undone.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('tiffin-period-delete-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('tiffin-period-delete-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    try {
      final ok = await onDelete(p.id);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Could not delete the period.')),
          );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (periods.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No subscription periods yet.',
              key: ValueKey('tiffin-periods-empty'),
            ),
          ),
        for (final p in periods)
          ListTile(
            key: ValueKey('tiffin-period-${p.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text('${p.start} to ${p.end}'),
            subtitle: Text('${p.allocation} meals'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: ValueKey('tiffin-period-edit-${p.id}'),
                  tooltip: 'Edit period',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(context, p),
                ),
                IconButton(
                  key: ValueKey('tiffin-period-delete-${p.id}'),
                  tooltip: 'Delete period',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context, p),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('tiffin-period-add'),
            icon: const Icon(Icons.add),
            label: const Text('Add period'),
            onPressed: () => _edit(context, null),
          ),
        ),
      ],
    );
  }
}

class _PeriodDialog extends StatefulWidget {
  const _PeriodDialog({
    required this.existing,
    required this.others,
    required this.onSubmit,
  });

  final Period? existing;
  final List<Period> others;
  final Future<bool> Function(String start, String end, int allocation)
  onSubmit;

  @override
  State<_PeriodDialog> createState() => _PeriodDialogState();
}

class _PeriodDialogState extends State<_PeriodDialog> {
  late String _start = widget.existing?.start ?? isoDate(DateTime.now());
  late String _end = widget.existing?.end ?? addDays(_start, 29);
  late final _alloc = TextEditingController(
    text: widget.existing?.allocation.toString() ?? '',
  );
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _alloc.dispose();
    super.dispose();
  }

  Future<void> _pick(bool start) async {
    final d = await _pickDate(context, start ? _start : _end);
    if (d != null && mounted) setState(() => start ? _start = d : _end = d);
  }

  Future<void> _submit() async {
    if (_busy) return;
    final alloc = int.tryParse(_alloc.text.trim());
    final err = alloc == null
        ? 'Enter the number of meals.'
        : validateAllocation(alloc) ??
              validatePeriod(
                _start,
                _end,
                widget.others,
                editingId: widget.existing?.id,
              );
    if (err != null) return setState(() => _error = err);
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final ok = await widget.onSubmit(_start, _end, alloc!);
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context);
      } else {
        setState(() => _error = _saveFailed);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add period' : 'Edit period'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton(
              key: const ValueKey('tiffin-period-start'),
              onPressed: _busy ? null : () => _pick(true),
              child: Text('Starts $_start'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('tiffin-period-end'),
              onPressed: _busy ? null : () => _pick(false),
              child: Text('Ends $_end'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('tiffin-period-allocation'),
              controller: _alloc,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: appFieldDecoration(
                context.palette,
                hint: 'Meals in this period',
              ),
            ),
            _errorText(context, _error, const ValueKey('tiffin-period-error')),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('tiffin-period-cancel'),
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('tiffin-period-save'),
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- Schedule

class _SlotRow {
  _SlotRow(String name, this.minutes, this.enabled)
    : name = TextEditingController(text: name);

  final TextEditingController name;
  int minutes;
  bool enabled;
  final Key key = UniqueKey();

  SlotInput toInput() =>
      SlotInput(name: name.text, minutes: minutes, enabled: enabled);
}

/// Seven-weekday slot editor with presets, "Copy schedule...", responsive meal
/// cards with full-width text inputs, clear day action, and an effective-from date.
class TiffinScheduleEditor extends StatefulWidget {
  const TiffinScheduleEditor({
    super.key,
    this.config,
    this.today,
    required this.onSave,
  });

  final TiffinConfig? config;
  final String? today;
  final SaveScheduleCallback onSave;

  @override
  State<TiffinScheduleEditor> createState() => _TiffinScheduleEditorState();
}

class _TiffinScheduleEditorState extends State<TiffinScheduleEditor> {
  late final Map<int, List<_SlotRow>> _rows = {
    for (var w = 1; w <= 7; w++) w: <_SlotRow>[],
  };
  late String _effectiveFrom = widget.today ?? isoDate(DateTime.now());
  int _weekday = 1;
  String? _error, _saveError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load(widget.config);
  }

  @override
  void didUpdateWidget(TiffinScheduleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.config != oldWidget.config) {
      _disposeRows();
      for (final w in _rows.keys) {
        _rows[w]!.clear();
      }
      _load(widget.config);
    }
  }

  @override
  void dispose() {
    _disposeRows();
    super.dispose();
  }

  void _disposeRows() {
    for (final list in _rows.values) {
      for (final r in list) {
        r.name.dispose();
      }
    }
  }

  void _load(TiffinConfig? config) {
    if (config == null || config.versions.isEmpty) return;
    final versions = [...config.versions]
      ..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    final current =
        versions.lastWhere(
          (v) => v.effectiveFrom.compareTo(_effectiveFrom) <= 0,
          orElse: () => versions.last,
        );
    final slots = config.slotRows.where((s) => s.versionId == current.id).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    for (final s in slots) {
      _rows[s.weekday]?.add(_SlotRow(s.name, s.scheduledMinutes, s.isEnabled));
    }
  }

  Map<int, List<SlotInput>> _inputs() => {
    for (final e in _rows.entries) e.key: [for (final r in e.value) r.toInput()],
  };

  void _revalidate() => _error = validateSlots(_inputs());

  Future<void> _pickTime(_SlotRow row) async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: row.minutes ~/ 60, minute: row.minutes % 60),
    );
    if (t == null || !mounted) return;
    setState(() {
      row.minutes = t.hour * 60 + t.minute;
      _revalidate();
    });
  }

  Future<void> _copy() async {
    final targets = await showDialog<Set<int>>(
      context: context,
      builder: (_) => _CopyDialog(from: _weekday),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    final copied = copyWeekday(_inputs(), _weekday, targets);
    setState(() {
      _disposeRows();
      for (final w in _rows.keys) {
        _rows[w] = [
          for (final s in copied[w] ?? const <SlotInput>[])
            _SlotRow(s.name, s.minutes, s.enabled),
        ];
      }
      _revalidate();
    });
  }

  void _applyPreset(String presetKey) {
    final currentInputs = _inputs();
    final sourceDay = _weekday;
    Set<int> targetDays = {};

    if (presetKey == 'mon_fri') {
      targetDays = {1, 2, 3, 4, 5}..remove(sourceDay);
    } else if (presetKey == 'mon_sat') {
      targetDays = {1, 2, 3, 4, 5, 6}..remove(sourceDay);
    } else if (presetKey == 'all') {
      targetDays = {1, 2, 3, 4, 5, 6, 7}..remove(sourceDay);
    }

    if (targetDays.isNotEmpty) {
      final copied = copyWeekday(currentInputs, sourceDay, targetDays);
      setState(() {
        _disposeRows();
        for (final w in _rows.keys) {
          _rows[w] = [
            for (final s in copied[w] ?? const <SlotInput>[])
              _SlotRow(s.name, s.minutes, s.enabled),
          ];
        }
        _revalidate();
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Applied ${_weekdayLong[sourceDay - 1]}\'s schedule to selected days.',
            ),
          ),
        );
    }
  }

  void _clearDay() {
    setState(() {
      for (final r in _rows[_weekday]!) {
        r.name.dispose();
      }
      _rows[_weekday]!.clear();
      _revalidate();
    });
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('Cleared all meals for ${_weekdayLong[_weekday - 1]}')),
      );
  }

  Future<void> _save() async {
    if (_busy) return;
    final byWeekday = _inputs();
    final err = validateSlots(byWeekday);
    setState(() {
      _error = err;
      _saveError = null;
    });
    if (err != null) return;
    setState(() => _busy = true);
    try {
      final ok = await widget.onSave(
        effectiveFrom: _effectiveFrom,
        byWeekday: byWeekday,
      );
      if (!mounted) return;
      setState(() => _saveError = ok ? null : _saveFailed);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saveError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rows = _rows[_weekday]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Quick Presets Selector
        Text(
          'Quick Schedule Presets',
          style: AppText.caption(p.muted).copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ActionChip(
                avatar: const Icon(Icons.flash_on_rounded, size: 14),
                label: const Text('Mon–Fri'),
                onPressed: _busy ? null : () => _applyPreset('mon_fri'),
              ),
              const SizedBox(width: AppSpacing.xs),
              ActionChip(
                avatar: const Icon(Icons.flash_on_rounded, size: 14),
                label: const Text('Mon–Sat'),
                onPressed: _busy ? null : () => _applyPreset('mon_sat'),
              ),
              const SizedBox(width: AppSpacing.xs),
              ActionChip(
                avatar: const Icon(Icons.flash_on_rounded, size: 14),
                label: const Text('All 7 Days'),
                onPressed: _busy ? null : () => _applyPreset('all'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        // Weekday Day Selector Chips with Meal Count Badges & High Contrast Styles
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            for (var w = 1; w <= 7; w++)
              ChoiceChip(
                key: ValueKey('tiffin-weekday-$w'),
                label: Text(
                  '${_weekdayShort[w - 1]} (${_rows[w]?.length ?? 0})',
                  style: TextStyle(
                    color: _weekday == w ? p.onPrimary : p.ink,
                    fontWeight: _weekday == w ? FontWeight.bold : FontWeight.w500,
                  ),
                ),
                selected: _weekday == w,
                selectedColor: p.primary,
                backgroundColor: p.surface2,
                checkmarkColor: p.onPrimary,
                showCheckmark: false,
                onSelected: _busy ? null : (_) => setState(() => _weekday = w),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _weekdayLong[_weekday - 1],
              style: AppText.bodyStrong(p.ink).copyWith(fontSize: 16),
            ),
            Row(
              children: [
                Text(
                  '${rows.length} meal${rows.length == 1 ? '' : 's'}',
                  style: AppText.caption(p.muted),
                ),
                if (rows.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.sm),
                  TextButton.icon(
                    onPressed: _busy ? null : _clearDay,
                    icon: Icon(Icons.clear_all_rounded, size: 16, color: p.expense),
                    label: Text('Clear day', style: TextStyle(color: p.expense, fontSize: 12)),
                  ),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),

        if (rows.isEmpty)
          Container(
            margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Center(
              child: Text(
                'No meals configured for ${_weekdayLong[_weekday - 1]} (0 meals).',
                key: const ValueKey('tiffin-slots-empty'),
                style: AppText.caption(p.muted),
              ),
            ),
          ),

        // Responsive Meal Cards with Full-Width Inputs
        for (var i = 0; i < rows.length; i++)
          Container(
            key: rows[i].key,
            margin: const EdgeInsets.only(top: AppSpacing.sm),
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: p.muted.withValues(alpha: 0.15)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: ValueKey('tiffin-slot-name-$_weekday-$i'),
                        controller: rows[i].name,
                        enabled: !_busy,
                        maxLength: maxSlotNameLength,
                        decoration: appFieldDecoration(p, hint: 'Meal name e.g. Lunch')
                            .copyWith(counterText: ''),
                        onChanged: (_) => setState(_revalidate),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    IconButton(
                      key: ValueKey('tiffin-slot-remove-$_weekday-$i'),
                      tooltip: 'Remove meal',
                      icon: Icon(Icons.delete_outline_rounded, color: p.expense),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              rows.removeAt(i).name.dispose();
                              _revalidate();
                            }),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    OutlinedButton.icon(
                      key: ValueKey('tiffin-slot-time-$_weekday-$i'),
                      icon: const Icon(Icons.access_time_rounded, size: 16),
                      onPressed: _busy ? null : () => _pickTime(rows[i]),
                      label: Text(_fmt(rows[i].minutes)),
                    ),
                    Row(
                      children: [
                        Text(
                          rows[i].enabled ? 'Enabled' : 'Disabled',
                          style: AppText.caption(
                            rows[i].enabled ? p.primary : p.muted,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Switch(
                          key: ValueKey('tiffin-slot-enabled-$_weekday-$i'),
                          value: rows[i].enabled,
                          onChanged: _busy
                              ? null
                              : (v) => setState(() {
                                  rows[i].enabled = v;
                                  _revalidate();
                                }),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),

        const SizedBox(height: AppSpacing.md),

        // Action Buttons Row: Add Meal & Copy Schedule
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('tiffin-slot-add'),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add meal'),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        rows.add(_SlotRow('', 12 * 60, true));
                        _revalidate();
                      }),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('tiffin-slot-copy'),
                icon: const Icon(Icons.copy_all_rounded, size: 18),
                label: const Text('Copy to...'),
                onPressed: _busy ? null : _copy,
              ),
            ),
          ],
        ),

        const SizedBox(height: AppSpacing.md),

        OutlinedButton.icon(
          key: const ValueKey('tiffin-effective-from'),
          icon: const Icon(Icons.event_available_rounded, size: 18),
          onPressed: _busy
              ? null
              : () async {
                  final d = await _pickDate(context, _effectiveFrom);
                  if (d != null && mounted) setState(() => _effectiveFrom = d);
                },
          label: Text('Effective from $_effectiveFrom'),
        ),

        _errorText(context, _error, const ValueKey('tiffin-schedule-error')),
        _errorText(context, _saveError, const ValueKey('tiffin-schedule-save-error')),
        const SizedBox(height: AppSpacing.lg),

        PrimaryButton(
          key: const ValueKey('tiffin-schedule-save'),
          label: 'Save schedule',
          loading: _busy,
          onPressed: _busy ? null : _save,
        ),
      ],
    );
  }
}

class _CopyDialog extends StatefulWidget {
  const _CopyDialog({required this.from});

  final int from;

  @override
  State<_CopyDialog> createState() => _CopyDialogState();
}

class _CopyDialogState extends State<_CopyDialog> {
  final Set<int> _targets = {};

  void _selectAll() {
    setState(() {
      _targets.addAll({1, 2, 3, 4, 5, 6, 7}..remove(widget.from));
    });
  }

  void _selectWeekdays() {
    setState(() {
      _targets.clear();
      _targets.addAll({1, 2, 3, 4, 5}..remove(widget.from));
    });
  }

  void _clearSelection() {
    setState(() {
      _targets.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return AlertDialog(
      title: Text('Copy ${_weekdayLong[widget.from - 1]}\'s Schedule'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Select destination days to receive this schedule:',
              style: AppText.caption(p.muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                TextButton(
                  onPressed: _selectWeekdays,
                  child: const Text('Mon–Fri'),
                ),
                TextButton(
                  onPressed: _selectAll,
                  child: const Text('Select All'),
                ),
                TextButton(
                  onPressed: _clearSelection,
                  child: Text('Clear', style: TextStyle(color: p.expense)),
                ),
              ],
            ),
            const Divider(),
            for (var w = 1; w <= 7; w++)
              if (w != widget.from)
                CheckboxListTile(
                  key: ValueKey('tiffin-copy-$w'),
                  title: Text(_weekdayLong[w - 1]),
                  value: _targets.contains(w),
                  activeColor: p.primary,
                  onChanged: (v) => setState(
                    () => v == true ? _targets.add(w) : _targets.remove(w),
                  ),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('tiffin-copy-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('tiffin-copy-apply'),
          onPressed: _targets.isEmpty ? null : () => Navigator.pop(context, _targets),
          child: const Text('Copy Schedule'),
        ),
      ],
    );
  }
}
