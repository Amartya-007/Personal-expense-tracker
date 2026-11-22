import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text.dart';
import '../../../data/models/tiffin_models.dart';
import '../../../data/repositories/tiffin_repository.dart';
import '../../../domain/tiffin/tiffin_dates.dart';
import '../../../domain/tiffin/tiffin_types.dart';
import '../../widgets/app_card.dart';

String _time(int minutes) {
  final h = minutes ~/ 60;
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '${h % 12 == 0 ? 12 : h % 12}:$m ${h < 12 ? 'AM' : 'PM'}';
}

String _statusLabel(MealStatus s) => switch (s) {
  MealStatus.pending => 'Pending',
  MealStatus.taken => 'Taken',
  MealStatus.skipped => 'Skipped',
  MealStatus.cancelled => 'Cancelled',
};

IconData _statusIcon(MealStatus s) => switch (s) {
  MealStatus.pending => Icons.schedule,
  MealStatus.taken => Icons.check_circle,
  MealStatus.skipped => Icons.remove_circle_outline,
  MealStatus.cancelled => Icons.cancel_outlined,
};

Color _statusColor(AppPalette p, MealStatus s) => switch (s) {
  MealStatus.taken => p.income,
  MealStatus.cancelled => p.expense,
  _ => p.muted,
};

class TiffinHistoryList extends StatelessWidget {
  const TiffinHistoryList({
    super.key,
    required this.entries,
    required this.bulkOperations,
    required this.filter,
    required this.onFilterChanged,
    required this.onClearFilters,
    required this.onUndo,
    required this.onLoadMore,
    this.slotOptions = const {},
    this.hasMore = false,
    this.isLoadingMore = false,
    this.onEntryTap,
  });

  final List<MealEntry> entries;
  final List<TiffinBulkRow> bulkOperations;
  final HistoryFilter filter;
  final ValueChanged<HistoryFilter> onFilterChanged;
  final VoidCallback onClearFilters;
  final ValueChanged<String> onUndo;
  final VoidCallback onLoadMore;
  final Map<String, String> slotOptions;
  final bool hasMore;
  final bool isLoadingMore;
  final ValueChanged<MealEntry>? onEntryTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final sorted = [...entries]
      ..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : a.scheduledMinutes.compareTo(b.scheduledMinutes);
      });

    final children = <Widget>[
      _FilterBar(
        filter: filter,
        slotOptions: slotOptions,
        onChanged: onFilterChanged,
      ),
      if (bulkOperations.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.md),
        Text('BULK SKIPS', style: AppText.overline(p.muted)),
        const SizedBox(height: AppSpacing.sm),
        for (final b in bulkOperations) _BulkTile(row: b, onUndo: onUndo),
      ],
      const SizedBox(height: AppSpacing.md),
    ];

    if (sorted.isEmpty) {
      children.add(_EmptyState(onClear: onClearFilters));
    } else {
      String? month;
      String? day;
      for (final e in sorted) {
        final m = e.date.substring(0, 7);
        if (m != month) {
          month = m;
          day = null;
          children.add(
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                DateFormat('MMMM yyyy').format(parseIsoDate(e.date)).toUpperCase(),
                style: AppText.overline(p.muted),
              ),
            ),
          );
        }
        if (e.date != day) {
          day = e.date;
          children.add(
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: 4),
              child: Text(
                DateFormat('EEE, d MMM').format(parseIsoDate(e.date)),
                style: AppText.section(p.ink),
              ),
            ),
          );
        }
        children.add(_EntryTile(entry: e, onTap: onEntryTap));
      }
      if (hasMore || isLoadingMore) {
        children.add(
          Center(
            child: isLoadingMore
                ? const Padding(
                    padding: EdgeInsets.all(AppSpacing.md),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : TextButton(
                    key: const ValueKey('tiffin-history-load-more'),
                    onPressed: onLoadMore,
                    child: const Text('Load more'),
                  ),
          ),
        );
      }
    }

    return SafeArea(
      top: false,
      bottom: true,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (hasMore && !isLoadingMore && n.metrics.extentAfter < 200) {
            onLoadMore();
          }
          return false;
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            math.max(bottomInset, 16.0) + AppSpacing.xl,
          ),
          children: children,
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.filter,
    required this.slotOptions,
    required this.onChanged,
  });

  final HistoryFilter filter;
  final Map<String, String> slotOptions;
  final ValueChanged<HistoryFilter> onChanged;

  HistoryFilter _with({
    String? month,
    String? start,
    String? end,
    MealStatus? status,
    String? slotKey,
  }) => HistoryFilter(
    month: month ?? filter.month,
    start: start ?? filter.start,
    end: end ?? filter.end,
    status: status ?? filter.status,
    slotKey: slotKey ?? filter.slotKey,
  );

  Future<void> _pickMonth(BuildContext context) async {
    final d = await showDatePicker(
      context: context,
      initialDate: filter.month == null
          ? DateTime.now()
          : parseIsoDate('${filter.month}-01'),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      helpText: 'Pick any day in the month',
    );
    if (d != null) {
      onChanged(_with(month: isoDate(d).substring(0, 7)));
    }
  }

  Future<void> _pickRange(BuildContext context) async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: filter.start == null || filter.end == null
          ? null
          : DateTimeRange(
              start: parseIsoDate(filter.start!),
              end: parseIsoDate(filter.end!),
            ),
    );
    if (r != null) {
      onChanged(_with(start: isoDate(r.start), end: isoDate(r.end)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hasRange = filter.start != null && filter.end != null;

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        InputChip(
          key: const ValueKey('tiffin-history-filter-month'),
          label: Text(
            filter.month == null
                ? 'Month'
                : DateFormat('MMM yyyy').format(parseIsoDate('${filter.month}-01')),
            style: TextStyle(
              color: filter.month != null ? p.onPrimary : p.ink,
              fontWeight: filter.month != null ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          selected: filter.month != null,
          selectedColor: p.primary,
          backgroundColor: p.surface2,
          deleteIconColor: filter.month != null ? p.onPrimary : p.ink,
          onPressed: () => _pickMonth(context),
          onDeleted: filter.month == null
              ? null
              : () => onChanged(
                  HistoryFilter(
                    start: filter.start,
                    end: filter.end,
                    status: filter.status,
                    slotKey: filter.slotKey,
                  ),
                ),
        ),
        InputChip(
          key: const ValueKey('tiffin-history-filter-range'),
          label: Text(
            hasRange
                ? '${DateFormat('d MMM').format(parseIsoDate(filter.start!))} – '
                      '${DateFormat('d MMM').format(parseIsoDate(filter.end!))}'
                : 'Date range',
            style: TextStyle(
              color: hasRange ? p.onPrimary : p.ink,
              fontWeight: hasRange ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          selected: hasRange,
          selectedColor: p.primary,
          backgroundColor: p.surface2,
          deleteIconColor: hasRange ? p.onPrimary : p.ink,
          onPressed: () => _pickRange(context),
          onDeleted: !hasRange
              ? null
              : () => onChanged(
                  HistoryFilter(
                    month: filter.month,
                    status: filter.status,
                    slotKey: filter.slotKey,
                  ),
                ),
        ),
        PopupMenuButton<MealStatus>(
          key: const ValueKey('tiffin-history-filter-status'),
          onSelected: (s) => onChanged(_with(status: s)),
          itemBuilder: (_) => [
            for (final s in MealStatus.values)
              PopupMenuItem(value: s, child: Text(_statusLabel(s))),
          ],
          child: InputChip(
            label: Text(
              filter.status == null ? 'Status' : _statusLabel(filter.status!),
              style: TextStyle(
                color: filter.status != null ? p.onPrimary : p.ink,
                fontWeight: filter.status != null ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            selected: filter.status != null,
            selectedColor: p.primary,
            backgroundColor: p.surface2,
            deleteIconColor: filter.status != null ? p.onPrimary : p.ink,
            onPressed: null,
            onDeleted: filter.status == null
                ? null
                : () => onChanged(
                    HistoryFilter(
                      month: filter.month,
                      start: filter.start,
                      end: filter.end,
                      slotKey: filter.slotKey,
                    ),
                  ),
          ),
        ),
        if (slotOptions.isNotEmpty)
          PopupMenuButton<String>(
            key: const ValueKey('tiffin-history-filter-slot'),
            onSelected: (k) => onChanged(_with(slotKey: k)),
            itemBuilder: (_) => [
              for (final e in slotOptions.entries)
                PopupMenuItem(value: e.key, child: Text(e.value)),
            ],
            child: InputChip(
              label: Text(
                filter.slotKey == null
                    ? 'Slot'
                    : slotOptions[filter.slotKey] ?? filter.slotKey!,
                style: TextStyle(
                  color: filter.slotKey != null ? p.onPrimary : p.ink,
                  fontWeight: filter.slotKey != null ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              selected: filter.slotKey != null,
              selectedColor: p.primary,
              backgroundColor: p.surface2,
              deleteIconColor: filter.slotKey != null ? p.onPrimary : p.ink,
              onPressed: null,
              onDeleted: filter.slotKey == null
                  ? null
                  : () => onChanged(
                      HistoryFilter(
                        month: filter.month,
                        start: filter.start,
                        end: filter.end,
                        status: filter.status,
                      ),
                    ),
            ),
          ),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, this.onTap});

  final MealEntry entry;
  final ValueChanged<MealEntry>? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = entry;
    final color = _statusColor(p, e.status);
    final times = [
      'Scheduled ${_time(e.scheduledMinutes)}',
      if (e.actualMinutes != null) 'Actual ${_time(e.actualMinutes!)}',
    ].join(' · ');
    final label = '${e.slotName}, ${_statusLabel(e.status)}, $times'
        '${e.reason == null ? '' : ', reason ${e.reason}'}';
    return Semantics(
      label: label,
      button: onTap != null,
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('tiffin-history-entry-${e.id}'),
        onTap: onTap == null ? null : () => onTap!(e),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_statusIcon(e.status), size: 20, color: color),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${e.slotName} · ${_statusLabel(e.status)}',
                      style: AppText.bodyStrong(p.ink),
                    ),
                    Text(times, style: AppText.caption(p.muted)),
                    if (e.reason != null && e.reason!.isNotEmpty)
                      Text(e.reason!, style: AppText.caption(p.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BulkTile extends StatelessWidget {
  const _BulkTile({required this.row, required this.onUndo});

  final TiffinBulkRow row;
  final ValueChanged<String> onUndo;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fmt = DateFormat('d MMM yyyy');
    final range = row.startDate == row.endDate
        ? fmt.format(parseIsoDate(row.startDate))
        : '${fmt.format(parseIsoDate(row.startDate))} – '
              '${fmt.format(parseIsoDate(row.endDate))}';
    final undone = row.undoneAt != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppCard(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(range, style: AppText.bodyStrong(p.ink)),
                  Text(
                    '${row.affectedCount} meals skipped'
                    '${row.scopeType == 'all' ? '' : ' · selected slots'}'
                    '${undone ? ' · undone' : ''}',
                    style: AppText.caption(p.muted),
                  ),
                  if (row.reason != null && row.reason!.isNotEmpty)
                    Text(row.reason!, style: AppText.caption(p.muted)),
                ],
              ),
            ),
            if (!undone)
              TextButton(
                key: ValueKey('tiffin-bulk-undo-${row.id}'),
                onPressed: () => onUndo(row.id),
                child: const Text('Undo'),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: Column(
        children: [
          Icon(Icons.history, size: 40, color: p.muted),
          const SizedBox(height: AppSpacing.sm),
          Text('No meals match', style: AppText.bodyStrong(p.ink)),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            key: const ValueKey('tiffin-history-clear-filters'),
            onPressed: onClear,
            child: const Text('Clear filters'),
          ),
        ],
      ),
    );
  }
}
