# Design Document: Tiffin Tracker

## Overview

The Tiffin Tracker adds a prepaid-meal module to MyKhata. A user defines a provider, one or more subscription periods with a meal allocation, and a per-weekday meal schedule. They then mark each scheduled meal Taken, Skipped, Cancelled or Pending on a monthly calendar. A credit ledger derives the remaining meal balance. Everything is offline and lives in the existing SQLite database file.

The design follows the existing code instead of introducing new layers:

- **Persistence:** new `tiffin_*` DDL strings in `DatabaseTables`, a v9 step in `DatabaseMigrations.migrate`, creation in `DatabaseHelper._onCreate`, and rows added to `deleteAllUserData`. `DatabaseHelper.schemaVersion` goes from 8 to 9. `BackupService` needs no change because `VACUUM INTO` snapshots the whole file (its only table check is for `transactions` and `accounts`).
- **Data access:** one `TiffinRepository` class that uses `DatabaseHelper.instance` and `Uuid`, like `RecurringPaymentRepository`. Multi-row writes use `db.transaction` and never call `AppLogger` inside the transaction (the logger writes to the same database).
- **State:** Riverpod `Provider` for the repository and `StateNotifier<AsyncValue<...>>` for screen state, as in `recurring_providers.dart`. `refreshAllAppData` only gains two `ref.invalidate` calls.
- **Navigation:** a `ListRowTile` in the Settings "data" section that calls `AppRoutes.push`, next to the Recurring payments and Khata rows.
- **Testability:** every rule that can be expressed without I/O (schedule resolution, month view, statistics, ledger transitions, carry-forward, bulk-skip planning) is a pure Dart function in `lib/domain/tiffin/`. The repository only loads rows, calls these functions and writes the result inside one transaction. Property-based tests target the pure layer and the repository on an in-memory database.

### Research findings that shaped the design

| Finding | Source | Consequence |
|---|---|---|
| `schemaVersion` is 8. Upgrades from below v8 run with `PRAGMA foreign_keys = OFF` (set in `onConfigure`), 8 to 9 runs with it ON. | `database_helper.dart` | The v9 step only creates tables and indexes with `IF NOT EXISTS`. It touches no existing table, so FK mode does not matter. |
| `createIndexes` is also run (inside try/catch) by the v7 and v8 steps. | `database_migrations.dart` | Tiffin indexes live in a separate list, `createTiffinIndexes`. The v9 step runs it explicitly. `_onCreate` runs it after the core list. Older upgrade paths cannot fail on a missing table. |
| Backup restore rejects files with `user_version` above `schemaVersion` and migrates older ones when reopened. | `backup_service.dart` | A v8 backup restores and the v9 step creates empty tiffin tables (Req 14.3). |
| `deleteAllUserData` deletes an explicit child-before-parent table list inside one transaction. | `database_helper.dart` | Tiffin tables are added at the top of that list in child-before-parent order. |
| No property-based testing library is installed. `sqflite_common_ffi` is already a dev dependency. | `pubspec.yaml` | Add `glados` as a dev dependency for property tests. Confirm it resolves with the project's Dart SDK when the task is executed. `kiri_check` is the fallback. |
| `Recurring_Payments_Module` is a separate table, repository, provider and screen. | `recurring_*` files | No import from or to it. No shared table. |

### Bounded limits (decided here, not in requirements.md)

The saved requirements leave limits open. These bounds are enforced by the domain validators and by `CHECK` constraints where practical.

| Item | Limit |
|---|---|
| Allocation | integer 0 to 9999 |
| Carry-forward maximum balance (Req 10.2) | integer 1 to 9999 |
| Expiry days (Req 10.3) | integer 1 to 3650 |
| Reason text | at most 200 characters, trimmed; empty is stored as NULL |
| Bulk Skip range | at most 366 days, counting both end dates |
| Provider name | 1 to 60 characters after trimming |
| Meal slot name | 1 to 30 characters after trimming |
| Meal slots per weekday | at most 10 |

### Design decisions that interpret or resolve the requirements

1. **One active provider in v1.** The schema has `provider_id` on every table, as Req 13 asks. The UI and repository operate on the single oldest provider row.
2. **Entries need a covering period.** `tiffin_meal_entries.period_id` is NOT NULL (Req 12.7). A date outside every period shows "no subscription covers this date" (Req 2.3), the quick actions are disabled, and a Bulk Skip reports those dates as outside any period without creating entries.
3. **Slot identity is the normalized name.** A slot key is the trimmed, lower-cased name. The unique constraint is `(provider_id, entry_date, slot_key)`. Renaming a slot in a new schedule version therefore creates a new slot from the effective date on. Old entries keep their name and time (Req 5.8).
4. **Actual time vs. "clear only when confirmed" (Req 6.7 vs 7.6 and the CHECK in 13.6).** `actual_minutes` is non-null only while the status is Taken. A second column, `remembered_actual_minutes`, keeps the previous Actual_Time when a Taken entry leaves Taken. It is cleared only when the user confirms clearing. Marking the meal Taken again offers the remembered time as the picker default.
5. **Calendar entries and schedule are merged, not exclusive.** Req 4.7 says indicators come from entries "instead of" the schedule. Read literally, a day where only the Evening meal was marked would lose its Morning indicator, which contradicts Req 3.2 and 4.6. The month view therefore shows every Meal_Entry of the date plus every enabled slot of the effective schedule that has no entry. The two sources agree except when a schedule version is back-dated.
6. **Carry-forward and expiry are derived rows.** The ledger is append-only (Req 9.6). When a past edit changes a carry amount, the repository appends delta rows (`carry_in` on the later period, `carry_out` on the earlier one) instead of editing old rows. One pure function computes the target carry and expiry for every period, and the repository appends the difference.
7. **Which policy governs a carry.** The Credit_Policy snapshot stored on the *receiving* (later) period governs the carry into it (Req 10.4, 10.9, 10.11). A period with no later period uses its own snapshot for expiry.
8. **Policy semantics.**
   - Carry all: carry all unused credits.
   - Carry capped at M: carry the lesser of unused and M. The excess stays in the earlier period's ledger, as under "disable carry-forward".
   - Disable: carry nothing; unused credits stay in the earlier period's ledger.
   - Expire after N days: carry all unused credits if the later period starts within N idle days of the earlier period's end. Otherwise the credits expire. An `expire` row is appended once today is more than N days after the earlier period's end.
9. **Bulk Skip counts only meals that change.** Meals already Skipped are listed in the preview as "already skipped" and are not counted or recorded in the Bulk_Operation.
10. **Edited-after detection for undo.** Each Meal_Entry has an integer `revision` that increments on every write. Each bulk change row stores the revision right after the bulk applied. Undo restores an entry only if its revision still equals that value (Req 8.13).
11. **Saving a schedule on an existing effective-from date** replaces the slots of that Schedule_Version in place. A different date creates a new Schedule_Version.

## Architecture

```mermaid
flowchart TD
    subgraph UI[presentation/screens/tiffin]
        TS[TiffinScreen]
        DD[DayDetailSheet]
        BS[BulkSkipSheet]
        HS[TiffinHistoryScreen]
        SS[TiffinSettingsScreen]
    end
    subgraph State[presentation/providers/tiffin_providers.dart]
        TN[tiffinProvider: TiffinNotifier]
        HN[tiffinHistoryProvider: TiffinHistoryNotifier]
        RP[tiffinRepositoryProvider]
    end
    subgraph Data[data]
        TR[TiffinRepository]
        TM[tiffin_models.dart]
    end
    subgraph Domain[domain/tiffin - pure Dart]
        SCH[schedule_resolver]
        MV[month_view + statistics]
        LG[ledger + carry_policy]
        BK[bulk_skip_planner]
        VAL[validators]
    end
    subgraph Core[core/database]
        DH[DatabaseHelper]
        DT[DatabaseTables]
        DM[DatabaseMigrations]
    end
    TS --> TN
    DD --> TN
    BS --> TN
    HS --> HN
    SS --> TN
    TN --> RP --> TR
    HN --> RP
    TR --> Domain
    TR --> TM
    TR --> DH
    DH --> DT
    DH --> DM
    DH -. same db file .-> BackupService
    DH -. deleteAllUserData .-> DataResetService
```

### Layering rules

- `domain/tiffin/*` imports only `dart:core`. It has no sqflite, Flutter or Riverpod import, so it runs in plain `dart test`.
- `TiffinRepository` is the only class that touches the `tiffin_*` tables. It does not import `RecurringPaymentRepository`, `TransactionRepository` or `AccountRepository`.
- Screens read only `tiffinProvider` and `tiffinHistoryProvider`.

### Write flow (example: mark Taken)

```mermaid
sequenceDiagram
    participant UI as DayDetailSheet
    participant N as TiffinNotifier
    participant R as TiffinRepository
    participant D as domain/ledger
    participant DB as sqflite
    UI->>N: setStatus(date, slotKey, taken, actualMinutes)
    N->>R: setMealStatus(...)
    R->>DB: transaction begin
    R->>DB: load period, entry (if any), schedule version
    R->>D: transitionEntry(old, request, now)
    D-->>R: new entry values + ledger rows
    R->>DB: upsert entry, insert ledger rows
    R->>D: planCarry(periods, today)
    R->>DB: append carry/expire delta rows
    R->>DB: transaction commit
    R-->>N: ok / TiffinException
    N->>R: load month snapshot
    N-->>UI: new AsyncValue
```

## Components and Interfaces

### New and changed files

| File | Change |
|---|---|
| `lib/core/database/database_tables.dart` | Add `createTiffin*Table` strings and `createTiffinIndexes`. Add `createTiffinIndexes` to `createIndexes`. |
| `lib/core/database/database_migrations.dart` | Add the v9 block. |
| `lib/core/database/database_helper.dart` | `schemaVersion = 9`. `_onCreate` creates the tables. `deleteAllUserData` deletes tiffin rows first. |
| `lib/domain/tiffin/` | New pure Dart: `tiffin_types.dart`, `tiffin_dates.dart`, `schedule_resolver.dart`, `month_view.dart`, `ledger.dart`, `carry_policy.dart`, `bulk_skip_planner.dart`, `validators.dart`. |
| `lib/data/models/tiffin_models.dart` | Row models with `toMap` and `fromMap`. |
| `lib/data/repositories/tiffin_repository.dart` | The repository. |
| `lib/presentation/providers/tiffin_providers.dart` | Providers and notifiers. |
| `lib/presentation/providers/data_refresh.dart` | Two `ref.invalidate` calls. |
| `lib/presentation/screens/tiffin/` | `tiffin_screen.dart`, `day_detail_sheet.dart`, `bulk_skip_sheet.dart`, `tiffin_history_screen.dart`, `tiffin_settings_screen.dart`, and small widgets (`tiffin_calendar.dart`, `tiffin_summary_card.dart`, `tiffin_stats_row.dart`). |
| `lib/presentation/screens/settings/settings_screen.dart` | One `ListRowTile` (emoji, "Tiffin tracker") and the reset confirmation text. |

### Domain types (`tiffin_types.dart`)

```dart
enum MealStatus { pending, taken, skipped, cancelled }          // stored as lower-case names
enum LedgerType { grant, consume, restore, carryIn, carryOut, expire, adjust }
enum CreditPolicyType { carryAll, carryCapped, expireAfterDays, noCarry }

class CreditPolicy { final CreditPolicyType type; final int? value; }   // value: cap or days

class SlotDef { final String name; final String key; final int minutes; final int sortOrder; }

class ScheduleVersion {
  final String id; final String effectiveFrom;                 // YYYY-MM-DD
  final Map<int, List<SlotDef>> slotsByWeekday;                // key 1 = Monday .. 7 = Sunday, enabled slots only
}

class Period { final String id; final String start, end; final int allocation; final CreditPolicy policy; }

class MealEntry {
  final String id, providerId, periodId, date, slotName, slotKey;
  final int scheduledMinutes; final MealStatus status;
  final int? actualMinutes, rememberedActualMinutes; final String? reason;
  final int statusChangedAt, revision;
}

class LedgerRow { final String periodId; final LedgerType type; final int amount; final String? entryId; final String date; }
```

### Pure functions (`lib/domain/tiffin/`)

```dart
// tiffin_dates.dart
String isoDate(DateTime d);                 // 'YYYY-MM-DD', local fields
DateTime parseIsoDate(String s);            // DateTime.utc(y, m, d); throws FormatException
int daysBetween(String a, String b);        // via UTC dates, immune to DST
int weekdayOf(String iso);                  // 1 = Monday .. 7 = Sunday

// schedule_resolver.dart
ScheduleVersion? effectiveVersion(List<ScheduleVersion> versions, String date);
List<SlotDef> slotsFor(List<ScheduleVersion> versions, String date);   // ordered by minutes, then sortOrder

// month_view.dart
class DayMeal { final String slotKey, slotName; final int scheduledMinutes;
                final MealStatus status; final String? entryId; final bool persisted; }
Map<String, List<DayMeal>> buildMonth(String yearMonth, List<ScheduleVersion> versions, List<MealEntry> entries);
class MonthStats { final int scheduled, taken, skipped, pending, percent; }
MonthStats monthStats(Map<String, List<DayMeal>> month);
int? actualDeltaMinutes(MealEntry e);       // actual - scheduled, null unless Taken

// ledger.dart
class Transition { final MealEntry next; final List<LedgerRow> rows; }
Transition transitionEntry(MealEntry? old, StatusRequest req, {required int nowMs, required String today, required int netConsume});
class PeriodTotals { final int allocationGrants, adjustments, carryIn, carryOut, expired, consumed, restored; int get balance; }
PeriodTotals totalsOf(Iterable<LedgerRow> rows);

// carry_policy.dart
int carryAmount(CreditPolicy policyOfLaterPeriod, int unused, int idleDays);
class PeriodFacts { final String id, start, end; final CreditPolicy policy; final int baseCredits; }
class CarryPlan { final Map<String, int> carryIn; final Map<String, int> expire; }   // targets by period id
CarryPlan planCarry(List<PeriodFacts> periodsSortedByStart, String today);

// bulk_skip_planner.dart
class BulkScope { final BulkScopeType type; final Set<String> slotKeys; }   // all | slots
class BulkPlan { final List<PlannedChange> changes; final List<PlannedChange> takenToOverwrite;
                 final int alreadySkipped; final List<String> datesOutsidePeriods; int get affected; }
BulkPlan planBulkSkip({required String start, required String end, required BulkScope scope,
    required List<ScheduleVersion> versions, required List<Period> periods, required List<MealEntry> existing});

// validators.dart  (each returns null when valid, otherwise a user-facing message)
String? validateAllocation(int v);  String? validateReason(String? s);
String? validatePeriod(String start, String end, List<Period> others, {String? editingId});
String? validateSlots(Map<int, List<SlotInput>> byWeekday);       // empty and duplicate names
String? validatePolicy(CreditPolicy p);  String? validateBulkRange(String start, String end);
```

A single-slot Bulk Skip scope ("Morning only") is `BulkScope(type: slots, slotKeys: {'morning'})`, so the UI's three choices (all, one, a set) map onto two stored scope types.

### `carryAmount` and `planCarry` rules

```
idleDays(prev, next) = max(0, daysBetween(prev.end, next.start) - 1)

carryAmount(policy, unused, idle):
  u = max(0, unused)
  carryAll:        u
  carryCapped(M):  min(u, M)
  noCarry:         0
  expireAfter(N):  idle <= N ? u : 0

planCarry(periods, today):
  carryIn[first] = 0
  for k in order:
    gross  = base[k] + carryIn[k]              // base = grant + adjust + consume + restore
    avail  = max(0, gross)
    if next exists:
      carryIn[k+1] = carryAmount(next.policy, avail, idleDays(k, next))
      governing = next.policy
    else:
      governing = k.policy
    carryOut = (next exists) ? carryIn[k+1] : 0
    expire[k] = (governing is expireAfter(N) && today > addDays(end[k], N)) ? avail - carryOut : 0
```

The repository stores `base` as the sum of the period's ledger rows excluding `carry_in`, `carry_out` and `expire` rows. After computing targets it compares them with the current sums of `carry_in`, `carry_out` and `expire` rows and appends the differences. A second run therefore appends nothing (idempotent).

### `TiffinRepository`

```dart
class TiffinRepository {
  TiffinRepository({DatabaseHelper? helper, DateTime Function()? now});   // now: injectable clock for tests

  // Configuration
  Future<TiffinConfig?> loadConfig();                       // provider, periods (sorted), schedule versions with slots
  Future<void> saveProvider({required String name, required CreditPolicy policy});
  Future<String> createPeriod({required String start, required String end, required int allocation});
  Future<void> updatePeriod(String id, {String? start, String? end, int? allocation});
  Future<int> countEntriesInPeriod(String id);
  Future<void> deletePeriod(String id);                     // deletes entries, ledger, bulk rows, period; then reconciles
  Future<void> saveSchedule({required String effectiveFrom, required Map<int, List<SlotInput>> byWeekday});

  // Tracking
  Future<MonthSnapshot> loadMonth(String yearMonth);        // entries, ledger totals per period, config
  Future<void> setMealStatus({required String date, required String slotKey, required MealStatus status,
      int? actualMinutes, String? reason, bool clearRememberedTime = false});
  Future<void> setActualTime({required String entryId, required int minutes});
  Future<void> setReason({required String entryId, required String? reason});

  // Bulk
  Future<BulkPlan> previewBulkSkip({required String start, required String end, required BulkScope scope});
  Future<String> applyBulkSkip({required BulkPlan plan, required bool overwriteTaken, String? reason, ...});
  Future<UndoResult> undoBulk(String bulkId);               // UndoResult { restored, leftUnchanged }

  // History
  Future<List<MealEntry>> historyPage({required HistoryFilter filter, required int limit, MealEntry? after});
  Future<List<BulkOperationRow>> bulkOperations();
}
```

Behaviours that need to be exact:

- `setMealStatus` runs in one `db.transaction`. It rejects `taken` for a date after today (Req 7.8). For a past date, `actualMinutes` is required (the UI opens the picker, Req 7.7). For today, a null `actualMinutes` becomes the current local minutes (Req 7.1).
- If no entry exists, it is created from the schedule version effective on that date. If the schedule defines no such slot on that date, the call fails with `TiffinException` (Req 8.15). If an entry exists, it is updated, so the unique constraint is never hit (Req 6.10).
- Every write ends with `_reconcile(txn)`, which loads all periods, runs `planCarry`, and appends delta rows. This covers Req 9.10, 10.11 and 16.1.
- Errors propagate as `TiffinException(message)` for validation failures or the original `DatabaseException`. SQLite rolls back the transaction, so no tiffin table changes (Req 13.10).

### Providers (`tiffin_providers.dart`)

```dart
final tiffinRepositoryProvider = Provider((ref) => TiffinRepository());

class TiffinState {            // immutable
  final TiffinConfig? config;          // null => empty state (Req 1.7)
  final String month;                  // 'YYYY-MM'
  final String selectedDate;           // YYYY-MM-DD, starts as today (Req 1.6)
  final Map<String, List<DayMeal>> days;
  final MonthStats stats;
  final PeriodSummary? summary;        // null when selectedDate is outside every period
}

class TiffinNotifier extends StateNotifier<AsyncValue<TiffinState>> {
  Future<void> reload();  void selectDate(String d);  Future<void> changeMonth(int delta);
  Future<void> setStatus(...);  Future<void> applyBulk(...);  Future<void> undoBulk(String id);
  // each mutation: await repo call, then reload() so stats and overview update (Req 3.5)
}
final tiffinProvider = StateNotifierProvider<TiffinNotifier, AsyncValue<TiffinState>>(...);

class TiffinHistoryNotifier extends StateNotifier<AsyncValue<HistoryState>> {
  // filters + keyset pages of 30 rows (Req 11.8); loadMore(); setFilter(); clearFilters()
}
final tiffinHistoryProvider = ...;
```

`refreshAllAppData` calls `ref.invalidate(tiffinProvider)` and `ref.invalidate(tiffinHistoryProvider)`. Both providers load on creation, so the next read after a restore, import or reset shows restored data (Req 14.4).

### Screens

- **TiffinScreen** (Req 1, 2, 3, 4): `Scaffold` with a header row (title, History and Settings icon buttons), then `TiffinSummaryCard`, `TiffinStatsRow`, `TiffinCalendar`, the selected date's meal tiles, and a quick-action row (Taken, Skipped, Bulk Skip). Built with `AsyncSection`, `SectionHeader`, `AppCard`, `AppText`, `AppSpacing` and `context.palette`. With no provider it shows the empty state with one button to the settings screen.
- **TiffinCalendar:** a 7-column `GridView` built by hand (no new package). Each day cell shows the date number and one indicator per `DayMeal`. An indicator is a 10 px glyph: Taken is a filled check circle, Skipped a skip icon, Pending an outlined circle, Cancelled a crossed circle. Colour comes from the palette. The slot is told apart by position in time order and by a one-letter label under a long press or in the semantics label ("Morning, taken").
- **DayDetailSheet:** `AppBottomSheet` listing each meal with name, scheduled time, actual time, status, an early/late label, and Taken, Skipped, Cancelled, Pending actions. Actions apply immediately with no confirm dialog (Req 6.5). The one dialog is "Clear the recorded time?" when leaving Taken (Req 6.7).
- **BulkSkipSheet:** start and end date pickers, scope chips (All meals, one slot per chip, multi-select), a reason field limited to 200 characters, a live preview from `previewBulkSkip` (dates, count, Taken meals, dates outside periods), and a Confirm button disabled when the count is 0 (Req 8.11). When Taken meals exist, a checkbox "Also skip these N taken meals" defaults to off (Req 8.8, 8.9).
- **TiffinHistoryScreen:** `ListView` grouped by month then day, newest first, with filter chips (month, date range, status, slot), a Bulk Operations section with an Undo action, and a "Clear filters" empty state.
- **TiffinSettingsScreen:** provider name and credit policy, a list of periods with add, edit and delete, and a weekday editor (seven tabs, slot rows with name, time, enabled switch, remove, "Copy to..." weekday multi-select, effective-from date defaulting to today).

## Data Models

### Entity relationships

```mermaid
erDiagram
    tiffin_providers ||--o{ tiffin_periods : has
    tiffin_providers ||--o{ tiffin_schedule_versions : has
    tiffin_schedule_versions ||--o{ tiffin_meal_slots : contains
    tiffin_providers ||--o{ tiffin_meal_entries : has
    tiffin_periods ||--o{ tiffin_meal_entries : contains
    tiffin_periods ||--o{ tiffin_credit_ledger : holds
    tiffin_meal_entries ||--o{ tiffin_credit_ledger : "consume/restore"
    tiffin_providers ||--o{ tiffin_bulk_operations : has
    tiffin_bulk_operations ||--o{ tiffin_bulk_changes : records
    tiffin_meal_entries ||--o{ tiffin_bulk_changes : "changed by"
```

### DDL

Conventions follow `DatabaseTables`: TEXT UUID keys, `CREATE TABLE IF NOT EXISTS`, INTEGER epoch milliseconds for instants, local `YYYY-MM-DD` TEXT for dates, INTEGER minutes from midnight for times (Req 13.3, 13.5).

```sql
CREATE TABLE IF NOT EXISTS tiffin_providers (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 60),
  policy_type TEXT NOT NULL DEFAULT 'carry_all'
    CHECK (policy_type IN ('carry_all','carry_capped','expire_after_days','no_carry')),
  policy_value INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  CHECK ((policy_type = 'carry_capped' AND policy_value BETWEEN 1 AND 9999)
      OR (policy_type = 'expire_after_days' AND policy_value BETWEEN 1 AND 3650)
      OR (policy_type IN ('carry_all','no_carry') AND policy_value IS NULL))
);

CREATE TABLE IF NOT EXISTS tiffin_periods (
  id TEXT PRIMARY KEY,
  provider_id TEXT NOT NULL,
  start_date TEXT NOT NULL,
  end_date TEXT NOT NULL,
  allocation INTEGER NOT NULL CHECK (allocation BETWEEN 0 AND 9999),
  policy_type TEXT NOT NULL,          -- snapshot of the provider policy when the period was created
  policy_value INTEGER,               -- same CHECKs as tiffin_providers
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  CHECK (end_date >= start_date),
  FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS tiffin_schedule_versions (
  id TEXT PRIMARY KEY,
  provider_id TEXT NOT NULL,
  effective_from TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE (provider_id, effective_from),
  FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS tiffin_meal_slots (
  id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL,
  weekday INTEGER NOT NULL CHECK (weekday BETWEEN 1 AND 7),
  name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 30),
  slot_key TEXT NOT NULL,
  scheduled_minutes INTEGER NOT NULL CHECK (scheduled_minutes BETWEEN 0 AND 1439),
  is_enabled INTEGER NOT NULL DEFAULT 1,
  sort_order INTEGER NOT NULL DEFAULT 0,
  UNIQUE (version_id, weekday, slot_key),
  FOREIGN KEY (version_id) REFERENCES tiffin_schedule_versions(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS tiffin_meal_entries (
  id TEXT PRIMARY KEY,
  provider_id TEXT NOT NULL,
  period_id TEXT NOT NULL,
  entry_date TEXT NOT NULL,
  slot_name TEXT NOT NULL,
  slot_key TEXT NOT NULL,
  scheduled_minutes INTEGER NOT NULL CHECK (scheduled_minutes BETWEEN 0 AND 1439),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending','taken','skipped','cancelled')),
  actual_minutes INTEGER CHECK (actual_minutes IS NULL OR actual_minutes BETWEEN 0 AND 1439),
  remembered_actual_minutes INTEGER
    CHECK (remembered_actual_minutes IS NULL OR remembered_actual_minutes BETWEEN 0 AND 1439),
  reason TEXT CHECK (reason IS NULL OR length(reason) <= 200),
  status_changed_at INTEGER NOT NULL,   -- also the cancellation timestamp when status = 'cancelled'
  revision INTEGER NOT NULL DEFAULT 1,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  CHECK (actual_minutes IS NULL OR status = 'taken'),
  UNIQUE (provider_id, entry_date, slot_key),
  FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE,
  FOREIGN KEY (period_id) REFERENCES tiffin_periods(id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS tiffin_credit_ledger (
  id TEXT PRIMARY KEY,
  provider_id TEXT NOT NULL,
  period_id TEXT NOT NULL,
  entry_id TEXT,
  entry_type TEXT NOT NULL
    CHECK (entry_type IN ('grant','consume','restore','carry_in','carry_out','expire','adjust')),
  amount INTEGER NOT NULL,
  ledger_date TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  CHECK (entry_type <> 'consume' OR amount = -1),
  CHECK (entry_type <> 'restore' OR amount = 1),
  CHECK (entry_type <> 'grant' OR amount >= 0),
  FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE,
  FOREIGN KEY (period_id) REFERENCES tiffin_periods(id) ON DELETE CASCADE,
  FOREIGN KEY (entry_id) REFERENCES tiffin_meal_entries(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS tiffin_bulk_operations (
  id TEXT PRIMARY KEY,
  provider_id TEXT NOT NULL,
  start_date TEXT NOT NULL,
  end_date TEXT NOT NULL,
  scope_type TEXT NOT NULL CHECK (scope_type IN ('all','slots')),
  scope_slot_keys TEXT,                 -- JSON array of slot keys when scope_type = 'slots'
  reason TEXT CHECK (reason IS NULL OR length(reason) <= 200),
  affected_count INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  undone_at INTEGER,
  CHECK (end_date >= start_date),
  FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS tiffin_bulk_changes (
  bulk_id TEXT NOT NULL,
  entry_id TEXT NOT NULL,
  period_id TEXT NOT NULL,              -- lets period deletion remove its bulk rows
  existed_before INTEGER NOT NULL,      -- 0 when the bulk created the entry
  prev_status TEXT,
  prev_actual_minutes INTEGER,
  prev_remembered_minutes INTEGER,
  prev_reason TEXT,
  revision_after INTEGER NOT NULL,
  PRIMARY KEY (bulk_id, entry_id),
  FOREIGN KEY (bulk_id) REFERENCES tiffin_bulk_operations(id) ON DELETE CASCADE,
  FOREIGN KEY (entry_id) REFERENCES tiffin_meal_entries(id) ON DELETE CASCADE,
  FOREIGN KEY (period_id) REFERENCES tiffin_periods(id) ON DELETE CASCADE
);
```

`tiffin_bulk_changes` uses a composite key of its parents' keys, which Req 13.3 allows.

### Indexes (`createTiffinIndexes`)

```sql
CREATE INDEX IF NOT EXISTS idx_tiffin_entries_date   ON tiffin_meal_entries(entry_date DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_tiffin_entries_status ON tiffin_meal_entries(status, entry_date DESC);
CREATE INDEX IF NOT EXISTS idx_tiffin_entries_period ON tiffin_meal_entries(period_id);
CREATE INDEX IF NOT EXISTS idx_tiffin_ledger_period  ON tiffin_credit_ledger(period_id, entry_type);
CREATE INDEX IF NOT EXISTS idx_tiffin_ledger_entry   ON tiffin_credit_ledger(entry_id);
CREATE INDEX IF NOT EXISTS idx_tiffin_periods_dates  ON tiffin_periods(provider_id, start_date, end_date);
CREATE INDEX IF NOT EXISTS idx_tiffin_versions_eff   ON tiffin_schedule_versions(provider_id, effective_from DESC);
CREATE INDEX IF NOT EXISTS idx_tiffin_bulk_changes_entry ON tiffin_bulk_changes(entry_id);
CREATE INDEX IF NOT EXISTS idx_tiffin_bulk_ops_created   ON tiffin_bulk_operations(created_at DESC);
```

The unique constraints already index `(provider_id, entry_date, slot_key)` and `(provider_id, effective_from)`. The `idx_tiffin_entries_date` index serves month loads and the history keyset query. The existing `schema_indexes_test.dart` may assert a full index list; if so, it is updated to include these.

### Migration and reset

```dart
// database_migrations.dart
if (oldVersion < 9 && newVersion >= 9) {
  for (final ddl in DatabaseTables.createTiffinTables) { await db.execute(ddl); }   // all IF NOT EXISTS
  for (final sql in DatabaseTables.createTiffinIndexes) { await db.execute(sql); }
}
```

```dart
// database_helper.dart
static const int schemaVersion = 9;
// _onCreate: schemaBatch.execute(...) for each tiffin table, after the group tables.
// deleteAllUserData: this list goes first in userTables
const tiffinTables = ['tiffin_bulk_changes','tiffin_bulk_operations','tiffin_credit_ledger',
  'tiffin_meal_entries','tiffin_meal_slots','tiffin_schedule_versions','tiffin_periods','tiffin_providers'];
```

The reset confirmation text in `settings_screen.dart` gains "tiffin record" in its list. The migration touches no existing table, so the v8 FK-off logic in `onConfigure` is unaffected. A v8 database gets a v9 migration, and the `mykhata_pre_v8` copy is not made (that copy runs only below v8).

### Ledger semantics

| Type | Sign | Written when |
|---|---|---|
| `grant` | + | Period created (amount = Allocation). |
| `adjust` | ± | Allocation edited (new minus old). |
| `consume` | -1 | An entry becomes Taken from another status. |
| `restore` | +1 | A Taken entry becomes another status (including Bulk overwrite and undo). |
| `carry_in` / `carry_out` | ± | Reconcile appends the difference between target and current carry. |
| `expire` | - | Reconcile when the expiry rule fires. |

Rules:

- **Balance of a period** = `SUM(amount)` of its ledger rows. Skipped, Cancelled and Pending rows never contribute (Req 9.2).
- **Available (Req 2.5)** = allocation grants + adjustments + carried-in + consume and restore rows (net, equals minus Taken count) + expire rows. Carry-out rows are part of the sum too, so a period that handed credits to the next one shows the reduced balance.
- **One active consume per entry (Req 9.7):** for an entry, `SUM(amount)` over its consume and restore rows is always 0 or -1. `transitionEntry` receives this net as `netConsume` and emits a consume row only when the entry becomes Taken and the net is 0, and a restore row only when the entry leaves Taken and the net is -1. Taken to Taken emits nothing.
- **Negative balance (Req 6.11):** nothing prevents the sum from going below zero. The UI shows it.

### Entry transition table

| From | To | Entry changes | Ledger |
|---|---|---|---|
| pending / skipped / cancelled | taken | status, `actual_minutes` = given time, `remembered_actual_minutes` = NULL | consume -1 |
| taken | taken | `actual_minutes` only if a new time is given | none |
| taken | pending / skipped / cancelled | `actual_minutes` = NULL. `remembered_actual_minutes` = old time, or NULL if the user confirmed clearing | restore +1 |
| pending / skipped / cancelled | any non-taken | status, reason | none |

Every row write sets `status_changed_at = now` when the status changed, `updated_at = now`, and `revision = revision + 1`. A reason edit alone (`setReason`) changes `reason`, `updated_at`, `revision` and nothing else (Req 7.4).

### Month view and statistics

```
buildMonth(ym, versions, entries):
  for each date d in ym:
    byKey   = entries on d keyed by slotKey                       // persisted rows
    sched   = slotsFor(versions, d) where key not in byKey        // virtual Pending slots
    meals   = [DayMeal from entries..., DayMeal(pending, persisted:false) from sched...]
    sort by scheduledMinutes, then slotKey
```

```
monthStats(month):
  scheduled = count of meals whose status != cancelled
              (persisted non-cancelled entries + virtual slots)      // Req 3.2
  taken, skipped = counts by status
  pending   = scheduled - taken - skipped
  percent   = scheduled == 0 ? 0 : round(100 * taken / scheduled)    // half away from zero
```

Future dates use the same function and show the virtual Pending slots, with no writes (Req 4.9). An entry whose slot the current schedule no longer defines still appears and counts (Req 16.6).

### Bulk Skip planning and apply

`planBulkSkip` iterates dates `start..end`, and for each date:

1. Finds the covering period. If none, the date goes to `datesOutsidePeriods` and nothing else happens.
2. Lists the date's meals using the same merge as `buildMonth` (entries plus virtual slots), filtered by the scope.
3. For each meal: existing Skipped means count `alreadySkipped`. Existing Taken goes to `takenToOverwrite` and `changes`. Anything else goes to `changes`.

`applyBulkSkip(plan, overwriteTaken)` in one transaction:

1. Insert the `tiffin_bulk_operations` row.
2. For each change (skipping Taken meals when `overwriteTaken` is false): record a `tiffin_bulk_changes` row with the previous values, create or update the entry as Skipped through `transitionEntry` (which appends a `restore` row for a Taken entry), then store the new `revision`.
3. Set `affected_count` to the number of recorded changes, then `_reconcile`.

`undoBulk(id)` in one transaction, for each change row: if the entry's `revision` equals `revision_after`, restore it (delete it if `existed_before = 0`, otherwise set the stored previous status, times and reason through `transitionEntry`, which appends a `consume` row when a Taken meal comes back). Otherwise count it as left unchanged. Then set `undone_at`, reconcile, and return `UndoResult(restored, leftUnchanged)`. Undoing an already undone operation throws `TiffinException`.

### Row models

`lib/data/models/tiffin_models.dart` holds `TiffinProviderRow`, `TiffinPeriodRow`, `TiffinVersionRow`, `TiffinSlotRow`, `TiffinEntryRow`, `TiffinLedgerRow`, `TiffinBulkRow`, each with `toMap` and `fromMap`, the same way `recurring_payment_model.dart` does. Bulk scope slot keys serialize with `jsonEncode` and parse with `jsonDecode`.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system-essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

Reflection on redundancy: the prework produced about 40 testable criteria. Criteria about status changes (6.2 to 6.8, 6.11, 6.12, 9.2, 9.6, 9.7, 9.9, 9.11, 16.1, 16.2, 12.7) all reduce to one ledger invariant over generated action sequences, so they are combined into Property 6, with one extra property for the entry/ledger consistency rules that are not about balance (Property 7). Criteria 2.1 and 2.5 share one decomposition (Property 8). The carry rules 10.4 to 10.8 collapse into a pure function property (Property 14), and the historical recalculation criteria 9.10 and 10.11 into one reconcile property (Property 15). Criteria 4.4, 4.6, 4.7, 4.11 and 16.6 are one month-view property.

### Property 1: Date and model round trip

*For any* valid calendar date, `parseIsoDate(isoDate(d))` returns that date. *For any* row model (provider, period, version, slot, entry, ledger row, bulk operation including its slot-key list), `fromMap(toMap(x))` equals `x`. *For any* minutes value from 0 to 1439 stored in a row, reading it back returns the same value.

**Validates: Requirements 13.5**

### Property 2: Effective schedule resolution

*For any* set of Schedule_Versions with distinct effective-from dates and *any* date, `slotsFor` returns the enabled slots of the weekday of that date taken from the version with the greatest effective-from date not after the date, ordered by scheduled time. It returns an empty list when no version qualifies or the weekday has no enabled slot.

**Validates: Requirements 4.6, 4.11, 5.1, 5.2, 5.6, 8.5**

### Property 3: Schedule changes never touch recorded meals

*For any* set of Meal_Entry rows and *any* new Schedule_Version saved with *any* effective-from date, every Meal_Entry row (slot name, scheduled time, status, actual time) is identical afterwards, and the Meal_Balance and month statistics of every date before the effective-from date are unchanged.

**Validates: Requirements 5.7, 5.8, 11.6, 16.3**

### Property 4: Slot validation and weekday copy

*For any* weekday slot list, `validateSlots` fails exactly when some name is empty after trimming or two names on the same weekday share a normalized key, and the message names the weekday and the slot. *For any* source weekday and *any* non-empty target set, copying makes each target weekday's slots equal to the source's slots (names, times, enabled flags).

**Validates: Requirements 5.4, 5.9, 5.10**

### Property 5: Month view merges entries and schedule

*For any* schedule versions, *any* month and *any* entries inside it, the meals of each date are exactly the date's Meal_Entry rows plus the enabled slots of the effective schedule that have no entry, ordered by time. Each entry keeps the name, time and status it was stored with, including entries whose slot the current schedule no longer defines. A date with no entries and no enabled slots has no meals. Every meal of a date after today that has no entry is Pending and not persisted.

**Validates: Requirements 4.4, 4.6, 4.7, 4.9, 4.11, 16.6**

### Property 6: Ledger invariant under status sequences

*For any* allocation from 0 to 9999, *any* period, and *any* sequence of status changes (Pending, Taken, Skipped, Cancelled) applied to *any* set of meals through the repository, the Meal_Balance of the period equals the grants plus adjustments plus carry-forwards minus carry-outs and expiries minus the number of Taken entries in that period. The balance depends only on the final set of Taken entries, so re-ordering the sequence while keeping each meal's final status gives the same balance. A balance below zero is allowed and Taken is still recorded. Changes to or from Skipped, Cancelled and Pending alone never change the balance. Rows present before an operation are present and unchanged after it.

**Validates: Requirements 6.2, 6.3, 6.4, 6.6, 6.7, 6.8, 6.11, 6.12, 9.2, 9.6, 9.9, 9.11, 16.1, 16.2, 17.12**

### Property 7: One entry and one active consume per meal

*For any* sequence of status requests, including repeats of Taken on the same meal, the repository holds at most one Meal_Entry per provider, date and slot key, each entry's period is the period containing its date, and for each entry the sum of its consume and restore ledger amounts is 0 when the entry is not Taken and -1 when it is Taken.

**Validates: Requirements 6.9, 6.10, 9.7, 12.7**

### Property 8: Period summary decomposition

*For any* set of ledger rows of a period, the displayed available credits equal allocation grants plus carry-in minus consumed minus expired plus adjustments (with consumed net of restores), and equal the plain sum of the rows. *For any* date outside every period, no summary is produced.

**Validates: Requirements 2.1, 2.3, 2.5**

### Property 9: Allocation edits append differences

*For any* sequence of allocation edits of a period, the sum of its grant and adjust rows equals the latest allocation, earlier rows are unchanged, and the counts of consumed and skipped meals are unchanged.

**Validates: Requirements 9.3, 9.4, 16.4**

### Property 10: Monthly statistics

*For any* month view, `scheduled` equals the meals whose status is not Cancelled, `pending` equals scheduled minus taken minus skipped, and `percent` equals the rounded `100 * taken / scheduled` (0 when scheduled is 0). The percent is always from 0 to 100.

**Validates: Requirements 3.2, 3.3**

### Property 11: Actual time rules

*For any* sequence of status changes, reason edits and time edits on an entry, `actual_minutes` is non-null exactly while the status is Taken. A reason edit never changes `actual_minutes`. When a Taken entry leaves Taken, the remembered time keeps the old Actual_Time unless the user confirmed clearing it. *For any* actual and scheduled minutes, the displayed difference equals actual minus scheduled and is labelled late when positive, early when negative.

**Validates: Requirements 7.3, 7.4, 7.5, 7.6, 6.7**

### Property 12: Taken date rule

*For any* date, marking a meal Taken succeeds when the date is today or earlier (with a time given for past dates) and fails with a message and no change to any table when the date is after today.

**Validates: Requirements 7.7, 7.8**

### Property 13: Bulk skip planning and validation

*For any* date range, scope, schedule versions, periods and existing entries, the planned changes are exactly the in-scope meals of the effective schedule (and existing entries) on dates covered by a period, excluding meals already Skipped. No plan contains a slot that neither the schedule nor an entry defines on its date. The plan's Taken list is exactly its in-scope Taken meals. A range whose end is before its start, or longer than 366 days, is rejected, and a plan with zero changes cannot be confirmed.

**Validates: Requirements 8.4, 8.5, 8.10, 8.11, 8.15**

### Property 14: Bulk skip application

*For any* prior state and plan, after applying it every changed meal is Skipped with the given reason. The Meal_Balance is unchanged when the plan had no Taken meal or overwrite was declined, and rises by the number of overwritten Taken meals when overwrite was confirmed. Taken meals are unchanged when overwrite is declined. Meals outside the plan are unchanged.

**Validates: Requirements 8.6, 8.7, 8.8, 8.9**

### Property 15: Bulk skip undo

*For any* state and applied Bulk_Operation, undoing it when no affected entry was edited restores every entry (status, actual time, reason, existence) and the Meal_Balance to their values before the operation. If some affected entries were edited in between, those entries are unchanged by the undo, all others are restored, and the reported count of unchanged entries equals the number edited.

**Validates: Requirements 8.12, 8.13, 16.5**

### Property 16: Carry amount per policy

*For any* policy, unused credits and idle-day count, `carryAmount` returns at most `max(0, unused)`. It equals `max(0, unused)` for carry-all, `min(unused, M)` for carry-capped, 0 for no-carry, and `max(0, unused)` for expire-after-N when idle days are at most N and 0 otherwise. For any generated period chain, the sum of carry-in amounts equals the negated sum of carry-out amounts.

**Validates: Requirements 10.4, 10.5, 10.6, 10.7, 10.8**

### Property 17: Historical recalculation

*For any* chain of periods and *any* edit of an old entry, after the repository reconciles, the carry-in, carry-out and expiry totals of every period equal the result of `planCarry` computed from scratch on the final entries. Running reconcile again appends no rows. Rows of earlier periods other than carry-out and expiry rows are unchanged.

**Validates: Requirements 9.10, 10.11**

### Property 18: Period and policy validation

*For any* set of existing periods and a candidate range, `validatePeriod` rejects exactly when the end is before the start or the range overlaps another period, and the message names the conflicting range. Editing a period's dates is rejected exactly when some entry falls outside the new range. *For any* policy values, `validatePolicy` accepts exactly cap values 1 to 9999 for carry-capped, day values 1 to 3650 for expire, allocation 0 to 9999, and reason length at most 200.

**Validates: Requirements 10.2, 10.3, 10.10, 12.2, 12.3, 12.4**

### Property 19: History filtering and paging

*For any* set of entries and *any* combination of month, date-range, status and slot filters, the history result equals the entries satisfying every active filter, ordered newest first. Reading all pages of the fixed page size and concatenating them gives that same list with no duplicate or missing entry.

**Validates: Requirements 11.1, 11.3, 11.8**

### Property 20: Independence from payments

*For any* sequence of tiffin operations, the rows of `transactions`, `accounts`, `balance_adjustments` and `recurring_payments` are identical before and after. *For any* recurring-payment action, the tiffin ledger rows are identical before and after.

**Validates: Requirements 9.8, 15.3, 15.4, 15.5**

## Error Handling

| Situation | Handling |
|---|---|
| Invalid input (empty or duplicate slot name, bad period, out-of-range allocation, policy value or reason, bulk range) | Domain validators return a message. The settings and bulk sheets show it inline and do not call the repository. The repository re-validates and throws `TiffinException(message)`, so a caller that skips the UI still cannot store invalid data. The CHECK constraints are the last line. |
| Taken on a future date | `TiffinException('Future meals cannot be marked Taken.')`. The sheet shows it in a snack bar. Nothing is written. |
| Meal slot not defined for the date | `TiffinException`. No entry is created (Req 8.15). |
| Date outside every period | The sheet disables actions and states that no subscription covers the date. The repository throws if called anyway. |
| Unique constraint hit by a race | `setMealStatus` reads the row inside the same transaction and updates it, so the constraint is never the control path. A raw duplicate insert throws `DatabaseException`, which a test asserts. |
| Transaction failure | `db.transaction` rolls back. The repository does not catch it. The notifier keeps its previous state and shows an error snack bar with the message. Nothing is logged inside the transaction (Req 13.9). Failures are logged by the notifier after the transaction has ended, with `LogCategory.settings` and without meal details. |
| Period edit leaves entries outside range | Rejected with the number of entries outside (Req 12.4). |
| Period delete | Confirm dialog with the entry count (Req 12.5). One transaction deletes ledger rows, bulk changes, bulk operations (of that period's entries), entries and the period, then reconciles the remaining periods. |
| Undo of an undone Bulk_Operation | `TiffinException`. The History button is hidden for undone operations. |
| Undo with edited entries | Not an error. `UndoResult.leftUnchanged` is shown as "N entries were edited since and were not changed." |
| Database newer than the app / restore of a newer backup | Handled by existing code (`DatabaseDowngradeException`, `BackupException`). Nothing new. |
| Restore of a v8 backup | The v9 migration creates empty tables. `loadConfig()` returns null and the screen shows the empty state. |
| Device time zone or clock change | Dates are stored as local text and times as minutes, so entries stay on their date. "Today" is read from the injected clock on each action. |
| Negative balance | Allowed. Shown in the expense colour with the label "over by N". |

## Testing Strategy

### Approach

Both unit tests and property tests are used. Unit tests cover concrete examples, UI interaction, migration, backup and reset. Property tests cover the 20 properties above.

### Property-based testing

- **Library:** `glados` (Dart), added under `dev_dependencies`. The task that adds it also confirms it resolves with the project's SDK. `kiri_check` is the fallback. No property-testing code is written from scratch.
- **Iterations:** every property test runs at least 100 iterations (`Glados(...).test` with `ExploreConfig(numRuns: 100)` or higher).
- **Tags:** each test carries a comment in the form `// Feature: tiffin-tracker, Property N: <property text>`.
- **One test per property.**
- **Pure properties (1, 2, 4, 5, 8, 10, 11 time delta, 13, 16, 18):** run in plain Dart on `lib/domain/tiffin`. Generators: ISO dates within 2024 to 2027, schedule versions with 0 to 4 slots per weekday and distinct effective dates, entries on random dates and slots, allocations 0 to 9999, policies from all four types with in-range values.
- **Repository properties (3, 6, 7, 9, 11, 12, 14, 15, 17, 19, 20):** run against a fresh in-memory database per iteration, using `sqflite_common_ffi` and `DatabaseHelper.setCustomDatabasePath(inMemoryDatabasePath)` the way existing tests do, with an injected clock. Action sequences are generated as lists of `(date, slotKey, status, optional time)` over a small date window so that repeated hits on the same meal are common. Keep sequences to 30 actions and the date window to 3 to 4 months so 100 iterations stay quick. Property 6 also uses small allocations (0 to 5) to force negative balances.
- **Property 20** snapshots the four payment tables (`SELECT *` sorted by id) before and after, and drives a recurring payment action through `RecurringPaymentRepository` in the second half.

### Unit and integration tests (examples, edge cases)

| Area | Tests (requirement) |
|---|---|
| Schedule | Weekday-specific schedule, weekend with one meal, mixed counts, no default slots, same effective date replaces slots (17.1, 5.5) |
| Transitions | Every ordered pair among Pending, Taken, Skipped, Cancelled with the balance checked after each (17.2) |
| Actual time | Current time for today with a fixed clock, picker default for past dates, preservation on reason edit, remembered time and confirmed clearing (17.3, 7.1, 7.7) |
| Bulk Skip | Range across weekdays with different schedules, Taken protection, declined and confirmed overwrite, undo, 0-meal range, range over 366 days (17.4) |
| Credits | Each policy at its boundary (idle days equal to N and N+1), expiry date recorded, policy change affects only later periods, historical edit recalculation (17.5, 10.9) |
| Schedule version | A new version leaves earlier entries unchanged (17.6) |
| Constraints | A second entry for the same provider, date and slot is rejected by SQLite. `actual_minutes` on a non-Taken row is rejected. A consume row of -2 is rejected (17.9, 13.6) |
| Migration | Build a v8 database with data (reuse the helpers in `lane0_paise_migration_test.dart`), open at v9, assert old rows unchanged, all `tiffin_*` tables and indexes exist, `user_version` is 9 (17.7) |
| Backup and reset | Backup then restore keeps tiffin rows and ledger totals. A v8 backup restores with empty tiffin tables. `deleteAllUserData` empties them in child-before-parent order without FK errors. Reset text mentions tiffin (17.8, 14.2 to 14.6, 16.7) |
| Failure | Inject a failure after the first write of a multi-row operation (a throwing second statement through a helper hook) and compare table snapshots (13.10) |
| Period deletion | Counts before and after delete (12.6) |
| Widgets | Calendar shows 2 indicators on a weekday and 1 on a weekend, highlights today and selected date differently, Day_Detail quick actions apply with no dialog, empty state, history empty state with clear-filters action (17.10, 1.7, 11.7) |
| Existing tests | Update only assertions that hardcode schema version 8, any explicit index-list assertion in `schema_indexes_test.dart`, and the reset text wording (17.11) |

### Not property tested, and why

- UI layout, theming and navigation (Req 1, 2.2, 3.1, 4.1 to 4.3, 4.5, 4.8, 4.10, 5.1 to 5.3, 8.1 to 8.3): rendering behaviour, covered by widget tests.
- Backup, restore and reset (Req 14): real files and services, so integration examples rather than 100-run properties.
- DDL and migration (Req 13): schema inspection and a migration example are enough, since behaviour does not vary with input.
- Code-structure rules (13.9, 13.11, 14.7): checked in review.
