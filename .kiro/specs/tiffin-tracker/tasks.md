# Implementation Plan: Tiffin Tracker

## Overview

The module is built in Dart/Flutter, matching the design. Work is split so several agents can run in parallel:

- Group 1 (schema, models, test support) and Group 2 (pure domain functions under `lib/domain/tiffin/`) have no dependency on each other and start together.
- Group 7 (presentational widgets) needs only the domain types, so it runs alongside the repository work in Group 3.
- Group 6 (providers) and Group 8 (screens) come last because they wire everything together.
- Each task writes to its own files. Tasks that share a file (`tiffin_repository.dart`, `tiffin_providers.dart`, `settings_screen.dart`) sit in different waves of the dependency graph.
- Property tests use `glados` and run at least 100 iterations. Repository property tests use a fresh in-memory database (`sqflite_common_ffi`) and an injected clock.

## Tasks

- [x] 1. Foundations: schema, models, shared test support
  - [x] 1.1 Add the `glados` dev dependency, domain types and date helpers
    - Add `glados` under `dev_dependencies` in `pubspec.yaml` and confirm `flutter pub get` resolves (fall back to `kiri_check` only if it does not)
    - Create `lib/domain/tiffin/tiffin_types.dart` (`MealStatus`, `LedgerType`, `CreditPolicyType`, `CreditPolicy`, `SlotDef`, `ScheduleVersion`, `Period`, `MealEntry`, `LedgerRow`) with no sqflite, Flutter or Riverpod imports
    - Create `lib/domain/tiffin/tiffin_dates.dart` (`isoDate`, `parseIsoDate`, `daysBetween`, `weekdayOf`, `addDays`) using UTC date arithmetic
    - _Requirements: 13.5, 13.11_

  - [x] 1.2 Add tiffin DDL, indexes, v9 migration, `_onCreate` and reset wiring
    - In `lib/core/database/database_tables.dart` add the eight `createTiffin*Table` strings and `createTiffinIndexes` exactly as in the design (CHECK, UNIQUE and FK clauses included). Do not add them to the existing `createIndexes` list
    - In `lib/core/database/database_migrations.dart` add the `oldVersion < 9` block that runs the tiffin tables then the tiffin indexes, all `IF NOT EXISTS`
    - In `lib/core/database/database_helper.dart` set `schemaVersion = 9`, create the tiffin tables and indexes in `_onCreate`, and delete the tiffin tables first in `deleteAllUserData` in child-before-parent order
    - _Requirements: 13.1, 13.2, 13.3, 13.4, 13.5, 13.6, 13.7, 13.8, 14.5_

  - [x] 1.3 Create row models
    - Create `lib/data/models/tiffin_models.dart` with `TiffinProviderRow`, `TiffinPeriodRow`, `TiffinVersionRow`, `TiffinSlotRow`, `TiffinEntryRow`, `TiffinLedgerRow`, `TiffinBulkRow`, `TiffinBulkChangeRow`, each with `toMap` and `fromMap` (follow `recurring_payment_model.dart`)
    - Bulk scope slot keys serialize with `jsonEncode` and `jsonDecode`
    - _Requirements: 13.2, 13.3, 13.5_

  - [x] 1.4 Write property test for date and model round trip
    - **Property 1: Date and model round trip**
    - **Validates: Requirements 13.5**

  - [x] 1.5 Write migration and schema constraint tests
    - New file `test/unit/tiffin_schema_migration_test.dart`
    - Build a v8 database with data (reuse helpers from `test/regression/lane0_paise_migration_test.dart`), open at v9, assert old rows are unchanged, all `tiffin_*` tables and indexes exist and `user_version` is 9
    - Fresh database creates the same tables and indexes
    - A second `Meal_Entry` for the same provider, date and slot is rejected; `actual_minutes` on a non-Taken row is rejected; a consume row of -2 is rejected; a minutes value of 1440 is rejected
    - _Requirements: 13.4, 13.6, 13.7, 13.8, 17.7, 17.9_

  - [x] 1.6 Update existing tests that hardcode schema version 8, the index list or the reset text
    - Review `test/unit/schema_indexes_test.dart`, `test/unit/delete_all_data_test.dart`, `test/regression/lane0_paise_migration_test.dart`, `test/regression/lane0_downgrade_test.dart` and `test/regression/lane3_restore_safety_test.dart`
    - Change only assertions that hardcode version 8, an exhaustive index or table list, or the reset wording; most already use `DatabaseHelper.schemaVersion` and need no change
    - Do not change any other assertion
    - _Requirements: 17.11_

  - [x] 1.7 Create shared test support
    - New file `test/support/tiffin_test_support.dart`: in-memory database setup with `DatabaseHelper.setCustomDatabasePath(inMemoryDatabasePath)`, a fixed injectable clock, a seeding helper for a provider, periods and schedule, and a snapshot helper for `SELECT *` of given tables sorted by id
    - Glados generators: ISO dates 2024 to 2027, weekday slot lists (0 to 4 slots), schedule versions with distinct effective dates, entries, credit policies in range, allocations 0 to 9999, and action sequences `(date, slotKey, status, optional minutes)` over a 3 to 4 month window
    - _Requirements: 17.12_

- [x] 2. Pure domain layer (`lib/domain/tiffin/`)
  - [x] 2.1 Implement schedule resolution
    - Create `schedule_resolver.dart` with `effectiveVersion` and `slotsFor` (enabled slots of the date's weekday from the latest version not after the date, ordered by minutes then sort order)
    - _Requirements: 4.6, 4.11, 5.1, 5.2, 5.6, 8.5_

  - [x] 2.2 Write property test for effective schedule resolution
    - **Property 2: Effective schedule resolution**
    - **Validates: Requirements 4.6, 4.11, 5.1, 5.2, 5.6, 8.5**

  - [x] 2.3 Implement validators
    - Create `validators.dart` with `validateAllocation`, `validateReason`, `validatePeriod`, `validateSlots`, `validatePolicy`, `validateBulkRange`, `validateProviderName`, and a `copyWeekday` helper that copies one weekday's slots to a target set
    - Apply the bounded limits from the design (allocation 0 to 9999, cap 1 to 9999, days 1 to 3650, reason 200, range 366, name 30, 10 slots per weekday)
    - Messages name the weekday and slot, the conflicting range, or the end-before-start rule
    - _Requirements: 5.4, 5.9, 5.10, 8.10, 10.2, 10.3, 10.10, 12.2, 12.3_

  - [x] 2.4 Write property test for slot validation and weekday copy
    - **Property 4: Slot validation and weekday copy**
    - **Validates: Requirements 5.4, 5.9, 5.10**

  - [x] 2.5 Write property test for period and policy validation
    - **Property 18: Period and policy validation**
    - Cover the pure part: `validatePeriod`, `validatePolicy`, `validateAllocation`, `validateReason`
    - **Validates: Requirements 10.2, 10.3, 10.10, 12.2, 12.3**

  - [x] 2.6 Implement ledger transitions and period totals
    - Create `ledger.dart` with `StatusRequest`, `Transition`, `transitionEntry` (the transition table in the design, including `remembered_actual_minutes` and revision increment), `PeriodTotals`/`totalsOf`, and `PeriodSummary` (allocation, carried in, consumed, skipped, pending, expired, adjustments, available)
    - Emit a consume row only when `netConsume` is 0 and the entry becomes Taken, and a restore row only when it leaves Taken with `netConsume` -1
    - _Requirements: 2.1, 2.5, 6.2, 6.3, 6.4, 6.6, 6.7, 7.4, 7.6, 9.2, 9.5, 9.7, 9.11_

  - [x] 2.7 Write property test for period summary decomposition
    - **Property 8: Period summary decomposition**
    - **Validates: Requirements 2.1, 2.3, 2.5**

  - [x] 2.8 Write property test for actual time rules
    - **Property 11: Actual time rules**
    - Cover the pure part: `transitionEntry` over generated status, reason and time edit sequences, and the early or late difference
    - **Validates: Requirements 6.7, 7.3, 7.4, 7.5, 7.6**

  - [x] 2.9 Write unit tests for every status transition
    - New file `test/unit/tiffin_transitions_test.dart`
    - Every ordered pair among Pending, Taken, Skipped, Cancelled with the resulting ledger rows and balance; Taken to Taken emits nothing; actual time preserved on a reason edit
    - _Requirements: 17.2, 17.3_

  - [x] 2.10 Implement carry-forward and expiry planning
    - Create `carry_policy.dart` with `carryAmount`, `PeriodFacts`, `CarryPlan` and `planCarry` as specified in the design (policy of the receiving period governs carry; expiry row once today is past end plus N days)
    - _Requirements: 10.4, 10.5, 10.6, 10.7, 10.8, 10.9, 10.11_

  - [x] 2.11 Write property test for carry amount per policy
    - **Property 16: Carry amount per policy**
    - **Validates: Requirements 10.4, 10.5, 10.6, 10.7, 10.8**

  - [x] 2.12 Write unit tests for credit policies
    - New file `test/unit/tiffin_credit_policy_test.dart`
    - Each policy at its boundary (idle days equal to N and N+1, cap equal to and above unused), chains of three periods, expiry date recorded, `planCarry` idempotent
    - _Requirements: 17.5, 10.9_

  - [x] 2.13 Implement month view and statistics
    - Create `month_view.dart` with `DayMeal`, `buildMonth` (entries plus virtual enabled slots without entries, sorted by minutes then key), `MonthStats`, `monthStats` (percent rounded half away from zero) and `actualDeltaMinutes`
    - _Requirements: 3.2, 3.3, 4.4, 4.6, 4.7, 4.9, 4.11, 7.5, 16.6_

  - [x] 2.14 Write property test for month view
    - **Property 5: Month view merges entries and schedule**
    - **Validates: Requirements 4.4, 4.6, 4.7, 4.9, 4.11, 16.6**

  - [x] 2.15 Write property test for monthly statistics
    - **Property 10: Monthly statistics**
    - **Validates: Requirements 3.2, 3.3**

  - [x] 2.16 Implement bulk skip planner
    - Create `bulk_skip_planner.dart` with `BulkScope`, `PlannedChange`, `BulkPlan` and `planBulkSkip` (dates outside periods reported, already Skipped counted but not changed, Taken meals listed)
    - _Requirements: 8.2, 8.4, 8.5, 8.8, 8.11, 8.15_

  - [x] 2.17 Write property test for bulk skip planning and validation
    - **Property 13: Bulk skip planning and validation**
    - **Validates: Requirements 8.4, 8.5, 8.10, 8.11, 8.15**

- [x] 3. Repository (`lib/data/repositories/tiffin_repository.dart`)
  - [x] 3.1 Implement configuration methods
    - Create `TiffinRepository` with an injectable `DatabaseHelper` and clock
    - Implement `loadConfig`, `saveProvider`, `createPeriod` (grant row, policy snapshot, overlap check), `updatePeriod` (date range check against entries, adjust row for allocation change), `countEntriesInPeriod`, `deletePeriod` (one transaction: ledger, bulk changes, bulk operations, entries, period), `saveSchedule` (new version, or replace slots when the effective date exists)
    - Re-validate with the domain validators and throw `TiffinException`; no logging inside transactions
    - Add `_reconcile(txn)` that loads periods and ledger sums, runs `planCarry`, and appends carry and expiry delta rows
    - _Requirements: 5.5, 5.6, 5.7, 5.8, 9.3, 9.4, 10.1, 10.4, 10.9, 12.1, 12.2, 12.3, 12.4, 12.5, 12.6, 13.9, 13.10_

  - [x] 3.2 Write property test for schedule changes
    - **Property 3: Schedule changes never touch recorded meals**
    - Also unit tests for weekday-specific schedules, a one-meal weekend, mixed counts, no default slots, and an earlier entry staying unchanged after a new version
    - **Validates: Requirements 5.7, 5.8, 11.6, 16.3, 17.1, 17.6**

  - [x] 3.3 Write property test for allocation edits
    - **Property 9: Allocation edits append differences**
    - **Validates: Requirements 9.3, 9.4, 16.4**

  - [x] 3.4 Write unit tests for periods
    - New file `test/unit/tiffin_period_repository_test.dart`
    - Overlap rejection, end-before-start rejection, edit rejected when entries fall outside the range (with count), delete removes entries, ledger and bulk rows, delete of an empty period
    - _Requirements: 10.10, 12.3, 12.4, 12.5, 12.6_

  - [x] 3.5 Implement tracking methods
    - Add `loadMonth`, `setMealStatus`, `setActualTime`, `setReason` to `TiffinRepository`
    - One transaction per call: read the covering period and any existing entry, create from the effective schedule when missing, call `transitionEntry`, upsert, append ledger rows, then `_reconcile`
    - Reject Taken after today; require minutes for past dates; use current local minutes for today; throw when no period covers the date or the schedule defines no such slot
    - _Requirements: 6.2, 6.3, 6.4, 6.6, 6.7, 6.8, 6.9, 6.10, 6.11, 6.12, 7.1, 7.2, 7.4, 7.6, 7.7, 7.8, 8.15, 9.7, 9.10, 10.11, 12.7_

  - [x] 3.6 Write property test for the ledger invariant
    - **Property 6: Ledger invariant under status sequences**
    - Use small allocations (0 to 5) so negative balances occur
    - **Validates: Requirements 6.2, 6.3, 6.4, 6.6, 6.7, 6.8, 6.11, 6.12, 9.2, 9.6, 9.9, 9.11, 16.1, 16.2, 17.12**

  - [x] 3.7 Write property test for one entry and one active consume per meal
    - **Property 7: One entry and one active consume per meal**
    - **Validates: Requirements 6.9, 6.10, 9.7, 12.7**

  - [x] 3.8 Write property tests for actual time and the Taken date rule
    - **Property 11: Actual time rules** (repository part: `actual_minutes` non-null exactly while Taken, remembered time kept unless clearing was confirmed)
    - **Property 12: Taken date rule**
    - **Validates: Requirements 6.7, 7.4, 7.6, 7.7, 7.8**

  - [x] 3.9 Write property test for historical recalculation
    - **Property 17: Historical recalculation**
    - **Validates: Requirements 9.10, 10.11**

  - [x] 3.10 Write unit tests for constraints and failure handling
    - New file `test/unit/tiffin_repository_integrity_test.dart`
    - A raw second insert for the same provider, date and slot throws; a status request on an existing meal updates instead of inserting; an injected failure after the first write of a multi-row operation leaves all tiffin tables unchanged (snapshot compare); negative balance still records Taken
    - _Requirements: 6.10, 6.11, 13.9, 13.10, 17.9_

  - [x] 3.11 Implement bulk skip methods
    - Add `previewBulkSkip`, `applyBulkSkip` and `undoBulk` to `TiffinRepository`
    - Apply: one transaction, bulk operation row, per-change rows with previous values and `revision_after`, entries set Skipped through `transitionEntry`, then `_reconcile`; Taken meals only when `overwriteTaken` is true
    - Undo: restore an entry only when its revision equals `revision_after` (delete entries the bulk created), return `UndoResult(restored, leftUnchanged)`, reject a second undo
    - _Requirements: 8.5, 8.6, 8.7, 8.8, 8.9, 8.12, 8.13, 8.14, 8.15_

  - [x] 3.12 Write property test for bulk skip application
    - **Property 14: Bulk skip application**
    - **Validates: Requirements 8.6, 8.7, 8.8, 8.9**

  - [x] 3.13 Write property test for bulk skip undo
    - **Property 15: Bulk skip undo**
    - **Validates: Requirements 8.12, 8.13, 16.5**

  - [x] 3.14 Write unit tests for bulk skip
    - New file `test/unit/tiffin_bulk_skip_test.dart`
    - Range across weekdays with different schedules, Taken protection with declined and confirmed overwrite, undo, undo after an edit, zero-meal range, range over 366 days, dates outside periods, individual edit of a bulk-created entry
    - _Requirements: 8.4, 8.8, 8.9, 8.10, 8.11, 8.14, 17.4_

  - [x] 3.15 Implement history queries
    - Add `historyPage` (keyset paging on `(entry_date, id)`, filters by month, date range, status and slot combined with AND, page size from the caller) and `bulkOperations` to `TiffinRepository`
    - _Requirements: 11.1, 11.2, 11.3, 11.4, 11.8_

  - [x] 3.16 Write property test for history filtering and paging
    - **Property 19: History filtering and paging**
    - **Validates: Requirements 11.1, 11.3, 11.8**

  - [x] 3.17 Write property test for independence from payments
    - **Property 20: Independence from payments**
    - Snapshot `transactions`, `accounts`, `balance_adjustments` and `recurring_payments` around tiffin operations, and the tiffin ledger around a recurring payment action
    - **Validates: Requirements 9.8, 15.3, 15.4, 15.5**

- [x] 4. Checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

- [x] 5. Backup, restore and reset tests
  - [x] 5.1 Write backup and restore tests
    - New file `test/regression/tiffin_backup_restore_test.dart`
    - Backup then restore keeps entries, ledger totals, schedule, periods and bulk operations identical; a backup made at v8 restores with empty tiffin tables and loads the empty state; ledger totals after restore match the displayed balances
    - _Requirements: 14.1, 14.2, 14.3, 16.7, 17.8_

  - [x] 5.2 Write reset tests
    - Extend `test/unit/delete_all_data_test.dart`: seed tiffin rows in every table, run `deleteAllUserData`, assert all eight tables are empty with no FK error, and a failing late step rolls tiffin deletions back
    - _Requirements: 14.5, 14.6_

- [x] 6. State and providers
  - [x] 6.1 Implement the tiffin providers and notifier
    - Create `lib/presentation/providers/tiffin_providers.dart` with `tiffinRepositoryProvider`, `TiffinState`, `TiffinNotifier` (`reload`, `selectDate`, `changeMonth`, `setStatus`, `applyBulk`, `undoBulk`, settings saves) and `tiffinProvider`
    - Every mutation awaits the repository then reloads so statistics and overview update; on failure keep the previous state and expose the message; log after the transaction ends
    - _Requirements: 1.6, 3.4, 3.5, 13.11_

  - [x] 6.2 Add the history notifier
    - In the same file add `HistoryState`, `TiffinHistoryNotifier` (filters, `loadMore` with page size 30, `clearFilters`) and `tiffinHistoryProvider`
    - _Requirements: 11.3, 11.7, 11.8, 13.11_

  - [x] 6.3 Invalidate tiffin providers on data refresh
    - In `lib/presentation/providers/data_refresh.dart` add `ref.invalidate(tiffinProvider)` and `ref.invalidate(tiffinHistoryProvider)` to `refreshAllAppData`
    - _Requirements: 13.11, 14.4_

- [x] 7. Presentational widgets (`lib/presentation/screens/tiffin/`)
  - [x] 7.1 Build the calendar widget
    - Create `tiffin_calendar.dart`: 7-column hand-built grid, month navigation, today highlight, a different selected-date highlight, one indicator per `DayMeal` ordered by time using distinct icon shapes plus colour for Taken, Skipped, Pending and Cancelled, semantics labels with slot name and status; takes plain data and callbacks
    - _Requirements: 1.4, 4.1, 4.2, 4.3, 4.4, 4.5, 4.8, 4.10, 4.11_

  - [x] 7.2 Build the summary card and statistics row
    - Create `tiffin_summary_card.dart` and `tiffin_stats_row.dart`: provider name, period range, allocation, consumed, skipped, pending, available, carried forward, one consumed-versus-remaining bar, "no subscription covers this date" message, negative balance shown as "over by N", and the six monthly statistics cards
    - _Requirements: 1.4, 2.1, 2.2, 2.3, 2.4, 3.1, 6.11, 9.1_

  - [x] 7.3 Build the Day_Detail sheet
    - Create `day_detail_sheet.dart` using `AppBottomSheet`: each meal with name, scheduled time, actual time, status, early or late label, and Taken, Skipped, Cancelled and Pending actions applied without a confirmation dialog; time picker for past-date Taken and for editing Actual_Time; "Clear the recorded time?" dialog when leaving Taken; future-date Taken shows the rejection message; actions disabled when no period covers the date
    - _Requirements: 6.1, 6.5, 6.7, 6.12, 7.2, 7.5, 7.7, 7.8, 8.14_

  - [x] 7.4 Build the Bulk Skip sheet
    - Create `bulk_skip_sheet.dart`: start and end date pickers, scope chips (all meals, one slot, a set of slots), reason field (200 characters), live preview (dates, count, Taken meals, dates outside periods), "Also skip these N taken meals" checkbox defaulting to off, confirm disabled for zero meals, inline end-before-start message
    - _Requirements: 8.1, 8.2, 8.3, 8.4, 8.8, 8.9, 8.10, 8.11_

  - [x] 7.5 Build the schedule and subscription editor widgets
    - Create `tiffin_settings_widgets.dart`: provider name and credit policy form with conditional cap or days field, period list with add, edit and delete confirmation showing the entry count, seven-weekday slot editor (name, time, enabled, remove), "Copy to..." weekday multi-select, effective-from date defaulting to today; show validator messages inline
    - _Requirements: 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.9, 5.10, 10.1, 10.2, 10.3, 10.10, 12.1, 12.2, 12.3, 12.4, 12.5_

  - [x] 7.6 Build the history list widget
    - Create `tiffin_history_widgets.dart`: entries grouped by month then day newest first, with date, slot, scheduled time, status, actual time and reason; filter chips (month, date range, status, slot); bulk operations list with an Undo action hidden once undone; empty state with a clear-filters action
    - _Requirements: 11.1, 11.2, 11.3, 11.4, 11.7_

  - [x] 7.7 Write widget tests for the calendar
    - New file `test/widget/tiffin_calendar_test.dart`
    - Two indicators on a weekday and one on a weekend, today and selected date highlighted differently, indicator shapes differ per status in light and dark themes, tap selects a date
    - _Requirements: 4.2, 4.3, 4.4, 4.5, 4.6, 17.10_

  - [x] 7.8 Write widget tests for the Day_Detail quick actions
    - New file `test/widget/tiffin_day_detail_test.dart`
    - Taken, Skipped and Cancelled invoke their callbacks with no dialog; leaving Taken asks about clearing the time; future Taken shows the rejection message; actions disabled without a period
    - _Requirements: 6.5, 6.7, 7.8, 17.10_

- [x] 8. Screens and navigation
  - [x] 8.1 Create the settings screen
    - Create `tiffin_settings_screen.dart` composing the editor widgets with `tiffinProvider`; saving calls the notifier and shows repository errors
    - _Requirements: 1.3, 1.7, 5.1, 5.6, 10.1, 12.1, 12.2_

  - [x] 8.2 Create the history screen
    - Create `tiffin_history_screen.dart` composing the history widgets with `tiffinHistoryProvider`; opening an entry opens the Day_Detail for its date; Undo reports the number of entries left unchanged
    - _Requirements: 1.3, 8.13, 11.5, 11.7_

  - [x] 8.3 Create the Tiffin_Screen
    - Create `tiffin_screen.dart` using `AsyncSection`, `SectionHeader` and `AppCard`: header with History and Settings buttons, summary, statistics, calendar, selected-date meals, Taken, Skipped and Bulk Skip quick actions; opens today's month with today selected; empty state with one action to the settings screen when no provider exists
    - Contains only elements that read or change tiffin data or navigate within the module
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 15.2_

  - [x] 8.4 Add the Settings row and reset wording
    - In `lib/presentation/screens/settings/settings_screen.dart` add a `ListRowTile` "Tiffin tracker" that calls `AppRoutes.push`, next to the Recurring payments and Khata rows, and add "tiffin record" to the delete-all confirmation message
    - No import from or change to the Recurring_Payments_Module
    - _Requirements: 1.1, 14.6, 15.1_

  - [x] 8.5 Write screen widget tests
    - New file `test/widget/tiffin_screen_test.dart` with provider overrides
    - Empty state shows one action to settings; Settings list row opens the screen; history empty state shows the clear-filters action; Bulk Skip confirm is disabled for zero meals
    - _Requirements: 1.1, 1.7, 8.11, 11.7, 17.10_

- [x] 9. Final checkpoint - Ensure all tests pass
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP
- Each task references specific requirements for traceability
- Property tests validate the 20 correctness properties in the design, one test per property, 100 or more iterations each
- Repository and presentational tasks can run in parallel with the domain tasks once their wave dependencies are done
- Requirement 15 is checked by Property 20 and by not importing the Recurring_Payments_Module anywhere in the new code

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2"] },
    { "id": 1, "tasks": ["1.3", "1.5", "1.6", "1.7", "2.1", "2.3", "2.6", "2.10"] },
    { "id": 2, "tasks": ["1.4", "2.2", "2.4", "2.5", "2.7", "2.8", "2.9", "2.11", "2.12", "2.13", "3.1"] },
    { "id": 3, "tasks": ["2.14", "2.15", "2.16", "3.2", "3.3", "3.4", "3.5", "7.1", "7.2", "7.3", "7.5", "7.6"] },
    { "id": 4, "tasks": ["2.17", "3.6", "3.7", "3.8", "3.9", "3.10", "3.11", "5.1", "5.2", "7.4", "7.7", "7.8"] },
    { "id": 5, "tasks": ["3.12", "3.13", "3.14", "3.15", "6.1"] },
    { "id": 6, "tasks": ["3.16", "3.17", "6.2", "8.1"] },
    { "id": 7, "tasks": ["6.3", "8.2"] },
    { "id": 8, "tasks": ["8.3"] },
    { "id": 9, "tasks": ["8.4", "8.5"] }
  ]
}
```
