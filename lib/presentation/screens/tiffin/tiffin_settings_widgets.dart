import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_palette.dart';
import '../../../data/repositories/tiffin_repository.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../../domain/tiffin/validators.dart';
import '../../widgets/field_decoration.dart';
import 'tiffin_design.dart';

typedef SaveProviderCallback = Future<bool> Function({
  required String name,
  required CreditPolicy policy,
});
typedef CreatePeriodCallback = Future<String?> Function({
  required String start,
  required String end,
  required int allocation,
});
typedef UpdatePeriodCallback = Future<bool> Function(
  String id, {
  String? start,
  String? end,
  int? allocation,
});
typedef DeletePeriodCallback = Future<bool> Function(String id);
typedef CountEntriesCallback = Future<int> Function(String id);
typedef SaveScheduleCallback = Future<bool> Function({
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

String _prettyDate(String iso) {
  try {
    return DateFormat('d MMM yyyy').format(parseIsoDate(iso));
  } on FormatException {
    return iso;
  }
}

Widget _errorText(BuildContext context, String? msg, Key key) => msg == null
    ? const SizedBox.shrink()
    : Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          msg,
          key: key,
          style: TextStyle(
            color: Theme.of(context).colorScheme.error,
            fontSize: 14,
          ),
        ),
      );

/// Comfortable full-width field decoration used across Tiffin settings.
InputDecoration _field(AppPalette p, {required String label, String? hint}) =>
    appFieldDecoration(p, hint: hint).copyWith(
      labelText: label,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    );

const _fieldText = TextStyle(fontSize: 16);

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

/// Footer with a quiet Cancel and a primary action, used by Tiffin sheets.
class _SheetFooter extends StatelessWidget {
  const _SheetFooter({
    required this.cancelKey,
    required this.actionKey,
    required this.actionLabel,
    required this.onAction,
    required this.onCancel,
    this.busy = false,
  });

  final Key cancelKey, actionKey;
  final String actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onCancel;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final media = MediaQuery.of(context);
    final bottom = media.viewInsets.bottom > 0 ? 0.0 : media.viewPadding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
        TiffinTokens.page,
        12,
        TiffinTokens.page,
        12 + bottom,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tiffinHairline(p))),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              key: cancelKey,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: onCancel,
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: FilledButton(
              key: actionKey,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: onAction,
              child: busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FittedBox(fit: BoxFit.scaleDown, child: Text(actionLabel)),
            ),
          ),
        ],
      ),
    );
  }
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
          enabled: !_busy,
          maxLength: maxProviderNameLength,
          style: _fieldText,
          textInputAction: TextInputAction.next,
          decoration: _field(p, label: 'Provider name'),
        ),
        _errorText(
          context,
          _nameError,
          const ValueKey('tiffin-provider-name-error'),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<CreditPolicyType>(
          isExpanded: true,
          key: const ValueKey('tiffin-policy-type'),
          initialValue: _type,
          style: TextStyle(color: p.ink, fontSize: 16),
          decoration: _field(p, label: 'Unused meal credits'),
          items: [
            for (final t in CreditPolicyType.values)
              DropdownMenuItem(value: t, child: Text(_label(t))),
          ],
          onChanged: _busy
              ? null
              : (t) => setState(() {
                  if (t != null) _type = t;
                  _policyError = null;
                }),
        ),
        if (_needsValue) ...[
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('tiffin-policy-value'),
            controller: _value,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            style: _fieldText,
            decoration: _field(
              p,
              label: _type == CreditPolicyType.carryCapped
                  ? 'Maximum meals carried'
                  : 'Days before credits expire',
            ),
          ),
        ],
        _errorText(
          context,
          _policyError,
          const ValueKey('tiffin-policy-error'),
        ),
        _errorText(
          context,
          _saveError,
          const ValueKey('tiffin-provider-save-error'),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('tiffin-provider-save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save provider'),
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
      showTiffinSheet<void>(
        context,
        title: existing == null ? 'Add period' : 'Edit period',
        selfScrolling: true,
        bodyBuilder: (_) => _PeriodSheet(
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
            style: TextButton.styleFrom(foregroundColor: ctx.palette.expense),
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
            SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', '')),
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (periods.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No subscription periods yet.',
              key: const ValueKey('tiffin-periods-empty'),
              style: TextStyle(color: p.muted, fontSize: 15),
            ),
          ),
        for (var i = 0; i < periods.length; i++) ...[
          if (i > 0) Divider(height: 1, color: tiffinHairline(p)),
          Container(
            key: ValueKey('tiffin-period-${periods[i].id}'),
            constraints: const BoxConstraints(minHeight: 64),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${_prettyDate(periods[i].start)} – ${_prettyDate(periods[i].end)}',
                        style: TextStyle(
                          color: p.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${periods[i].allocation} meals',
                        style: TextStyle(color: p.muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('tiffin-period-edit-${periods[i].id}'),
                  tooltip: 'Edit period',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(context, periods[i]),
                ),
                IconButton(
                  key: ValueKey('tiffin-period-delete-${periods[i].id}'),
                  tooltip: 'Delete period',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context, periods[i]),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('tiffin-period-add'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(TiffinTokens.minTap),
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add period'),
          onPressed: () => _edit(context, null),
        ),
      ],
    );
  }
}

class _PeriodSheet extends StatefulWidget {
  const _PeriodSheet({
    required this.existing,
    required this.others,
    required this.onSubmit,
  });

  final Period? existing;
  final List<Period> others;
  final Future<bool> Function(String start, String end, int allocation)
  onSubmit;

  @override
  State<_PeriodSheet> createState() => _PeriodSheetState();
}

class _PeriodSheetState extends State<_PeriodSheet> {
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
    final p = context.palette;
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
                Row(
                  children: [
                    Expanded(
                      child: _DateField(
                        key: const ValueKey('tiffin-period-start'),
                        label: 'Starts',
                        value: _prettyDate(_start),
                        onTap: _busy ? null : () => _pick(true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _DateField(
                        key: const ValueKey('tiffin-period-end'),
                        label: 'Ends',
                        value: _prettyDate(_end),
                        onTap: _busy ? null : () => _pick(false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('tiffin-period-allocation'),
                  controller: _alloc,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  style: _fieldText,
                  decoration: _field(p, label: 'Meals in this period'),
                  onSubmitted: (_) => _submit(),
                ),
                _errorText(
                  context,
                  _error,
                  const ValueKey('tiffin-period-error'),
                ),
              ],
            ),
          ),
        ),
        _SheetFooter(
          cancelKey: const ValueKey('tiffin-period-cancel'),
          actionKey: const ValueKey('tiffin-period-save'),
          actionLabel: 'Save',
          busy: _busy,
          onCancel: _busy ? null : () => Navigator.pop(context),
          onAction: _busy ? null : _submit,
        ),
      ],
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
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
      label: '$label $value. Change date',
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

/// Weekly meal editor: a seven-day selector, the meals of the chosen day as
/// roomy cards, and a Copy sheet that shows exactly which days will change.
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
    final current = versions.lastWhere(
      (v) => v.effectiveFrom.compareTo(_effectiveFrom) <= 0,
      orElse: () => versions.last,
    );
    final slots =
        config.slotRows.where((s) => s.versionId == current.id).toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    for (final s in slots) {
      _rows[s.weekday]?.add(_SlotRow(s.name, s.scheduledMinutes, s.isEnabled));
    }
  }

  Map<int, List<SlotInput>> _inputs() => {
    for (final e in _rows.entries)
      e.key: [for (final r in e.value) r.toInput()],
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
    final counts = {for (var w = 1; w <= 7; w++) w: _rows[w]!.length};
    final from = _weekday;
    final targets = await showTiffinSheet<Set<int>>(
      context,
      title: 'Copy ${_weekdayLong[from - 1]} to',
      selfScrolling: true,
      bodyBuilder: (_) => _CopySheet(from: from, counts: counts),
    );
    if (targets == null || targets.isEmpty || !mounted) return;
    final copied = copyWeekday(_inputs(), from, targets);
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
    final names = [
      for (final w in (targets.toList()..sort())) _weekdayShort[w - 1],
    ].join(', ');
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text('Copied to $names. Save to keep the changes.')),
      );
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
        SnackBar(
          content: Text('Cleared all meals for ${_weekdayLong[_weekday - 1]}'),
        ),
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
    final motion = tiffinMotion(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Day selector: one row, selected day is a solid fill with a check-free
        // high-contrast label; the count shows what each day already holds.
        Row(
          children: [
            for (var w = 1; w <= 7; w++)
              Expanded(
                child: _DayChip(
                  key: ValueKey('tiffin-weekday-$w'),
                  label: _weekdayShort[w - 1],
                  fullName: _weekdayLong[w - 1],
                  count: _rows[w]!.length,
                  selected: _weekday == w,
                  onTap: _busy ? null : () => setState(() => _weekday = w),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  _weekdayLong[_weekday - 1],
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            Text(
              '${rows.length} meal${rows.length == 1 ? '' : 's'}',
              style: TextStyle(color: p.muted, fontSize: 14),
            ),
            if (rows.isNotEmpty)
              TextButton(
                key: const ValueKey('tiffin-slot-clear'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, TiffinTokens.minTap),
                  foregroundColor: p.expense,
                ),
                onPressed: _busy ? null : _clearDay,
                child: const Text('Clear day'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        AnimatedSize(
          duration: motion,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: tiffinSurface(p),
                  child: Text(
                    'No meals on ${_weekdayLong[_weekday - 1]}. Add one below, or copy another day.',
                    key: const ValueKey('tiffin-slots-empty'),
                    style: TextStyle(color: p.muted, fontSize: 15, height: 1.4),
                  ),
                ),
              for (var i = 0; i < rows.length; i++) _slotCard(p, rows, i),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('tiffin-slot-add'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(TiffinTokens.minTap),
                ),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Add meal'),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        rows.add(_SlotRow('', 12 * 60, true));
                        _revalidate();
                      }),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('tiffin-slot-copy'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(TiffinTokens.minTap),
                ),
                icon: const Icon(Icons.copy_all_rounded, size: 20),
                label: const Text('Copy to…'),
                onPressed: _busy ? null : _copy,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text('Applies from', style: TextStyle(color: p.muted, fontSize: 13)),
        const SizedBox(height: 8),
        _DateField(
          key: const ValueKey('tiffin-effective-from'),
          label: 'Effective from',
          value: _prettyDate(_effectiveFrom),
          onTap: _busy
              ? null
              : () async {
                  final d = await _pickDate(context, _effectiveFrom);
                  if (d != null && mounted) setState(() => _effectiveFrom = d);
                },
        ),
        _errorText(context, _error, const ValueKey('tiffin-schedule-error')),
        _errorText(
          context,
          _saveError,
          const ValueKey('tiffin-schedule-save-error'),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('tiffin-schedule-save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save schedule'),
        ),
      ],
    );
  }

  Widget _slotCard(AppPalette p, List<_SlotRow> rows, int i) {
    final row = rows[i];
    return Container(
      key: row.key,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: tiffinSurface(p),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: ValueKey('tiffin-slot-name-$_weekday-$i'),
            controller: row.name,
            enabled: !_busy,
            maxLength: maxSlotNameLength,
            style: _fieldText,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            decoration: _field(
              p,
              label: 'Meal name',
              hint: 'e.g. Lunch',
            ).copyWith(counterText: ''),
            onChanged: (_) => setState(_revalidate),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: ValueKey('tiffin-slot-time-$_weekday-$i'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(TiffinTokens.minTap),
                  ),
                  icon: const Icon(Icons.schedule_rounded, size: 18),
                  onPressed: _busy ? null : () => _pickTime(row),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(_fmt(row.minutes)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Text(
                        row.enabled ? 'Enabled' : 'Disabled',
                        style: TextStyle(
                          color: row.enabled ? p.ink : p.muted,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Switch(
                      key: ValueKey('tiffin-slot-enabled-$_weekday-$i'),
                      value: row.enabled,
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                              row.enabled = v;
                              _revalidate();
                            }),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('tiffin-slot-remove-$_weekday-$i'),
              style: TextButton.styleFrom(
                foregroundColor: p.expense,
                minimumSize: const Size(48, TiffinTokens.minTap),
              ),
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              label: const Text('Remove meal'),
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      rows.removeAt(i).name.dispose();
                      _revalidate();
                    }),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({
    super.key,
    required this.label,
    required this.fullName,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label, fullName;
  final int count;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fg = selected ? p.onPrimary : p.ink;
    final sub = selected ? p.onPrimary : p.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: '$fullName, $count meal${count == 1 ? '' : 's'}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(TiffinTokens.rControl),
        onTap: onTap,
        child: AnimatedContainer(
          duration: tiffinMotion(context),
          curve: Curves.easeOutCubic,
          constraints: const BoxConstraints(minHeight: 60),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: selected ? p.primary : p.surface,
            borderRadius: BorderRadius.circular(TiffinTokens.rControl),
            border: Border.all(color: selected ? p.primary : tiffinHairline(p)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                count == 0 ? '–' : '$count',
                style: TextStyle(color: sub, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Day picker for Copy: presets, one row per other day showing what it holds
/// now, and a footer that stays visible.
class _CopySheet extends StatefulWidget {
  const _CopySheet({required this.from, required this.counts});

  final int from;
  final Map<int, int> counts;

  @override
  State<_CopySheet> createState() => _CopySheetState();
}

class _CopySheetState extends State<_CopySheet> {
  final Set<int> _targets = {};

  void _set(Set<int> days) => setState(() {
    _targets
      ..clear()
      ..addAll(days..remove(widget.from));
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final n = widget.counts[widget.from] ?? 0;
    final others = [
      for (var w = 1; w <= 7; w++)
        if (w != widget.from) w,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              TiffinTokens.page,
              0,
              TiffinTokens.page,
              16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${_weekdayLong[widget.from - 1]} has $n meal${n == 1 ? '' : 's'}. '
                  'Chosen days will be replaced with the same meals.',
                  style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Preset(
                      label: 'Mon–Fri',
                      onTap: () => _set({1, 2, 3, 4, 5}),
                    ),
                    _Preset(
                      label: 'Mon–Sat',
                      onTap: () => _set({1, 2, 3, 4, 5, 6}),
                    ),
                    _Preset(label: 'Weekend', onTap: () => _set({6, 7})),
                    _Preset(
                      label: 'All days',
                      onTap: () => _set({1, 2, 3, 4, 5, 6, 7}),
                    ),
                    _Preset(label: 'Clear', onTap: () => _set({})),
                  ],
                ),
                const SizedBox(height: 8),
                for (final w in others)
                  CheckboxListTile(
                    key: ValueKey('tiffin-copy-$w'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      _weekdayLong[w - 1],
                      style: TextStyle(color: p.ink, fontSize: 16),
                    ),
                    subtitle: Text(
                      _targets.contains(w)
                          ? 'Will have $n meal${n == 1 ? '' : 's'} (now ${widget.counts[w] ?? 0})'
                          : 'Now ${widget.counts[w] ?? 0} meal${(widget.counts[w] ?? 0) == 1 ? '' : 's'}',
                      style: TextStyle(
                        color: _targets.contains(w) ? p.primary : p.muted,
                        fontSize: 13,
                      ),
                    ),
                    value: _targets.contains(w),
                    onChanged: (v) => setState(
                      () => v == true ? _targets.add(w) : _targets.remove(w),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _SheetFooter(
          cancelKey: const ValueKey('tiffin-copy-cancel'),
          actionKey: const ValueKey('tiffin-copy-apply'),
          actionLabel: _targets.isEmpty
              ? 'Choose days'
              : 'Copy to ${_targets.length} day${_targets.length == 1 ? '' : 's'}',
          onCancel: () => Navigator.pop(context),
          onAction: _targets.isEmpty
              ? null
              : () => Navigator.pop(context, Set<int>.of(_targets)),
        ),
      ],
    );
  }
}

class _Preset extends StatelessWidget {
  const _Preset({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      label: 'Select $label',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(TiffinTokens.rControl),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: TiffinTokens.minTap,
            minWidth: TiffinTokens.minTap,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: tiffinSurface(p, radius: TiffinTokens.rControl),
          child: Text(
            label,
            style: TextStyle(
              color: p.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
