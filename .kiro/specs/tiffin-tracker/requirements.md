# Requirements Document

## Introduction

The Tiffin Tracker is a module of the MyKhata Flutter app. It tracks a prepaid tiffin (meal box) subscription: which meals are scheduled each day, which were received, which were skipped or cancelled, and how many meal credits remain. It works fully offline and stores everything in the existing MyKhata SQLite database.

Codebase findings that shape these requirements:

- Persistence: a single `DatabaseHelper` singleton (sqflite). Schema version is `DatabaseHelper.schemaVersion` (currently 8). DDL lives in `DatabaseTables`, upgrades in `DatabaseMigrations.migrate`, and fresh installs run `_onCreate`. Primary keys are TEXT UUIDs (`uuid` package). Instants are INTEGER epoch milliseconds. Money is INTEGER paise. Foreign keys are ON.
- State: Riverpod. Repositories are plain classes created through a `Provider`. List state uses `StateNotifier<AsyncValue<...>>`. `refreshAllAppData` reloads data after restore, import and reset.
- Backup: `BackupService` stores a `VACUUM INTO` snapshot of the whole database file in a zip with a manifest and checksum. Restore replaces the file, reopens it, runs migrations for older schemas, and rejects backups newer than `schemaVersion`. New tables are therefore included automatically, provided they live in the same database file.
- Reset: `DatabaseHelper.deleteAllUserData` deletes user tables in an explicit child-before-parent list. Tiffin tables must be added to it.
- Navigation: `AppRoutes.push` and `AppRoutes.pushModal` with `MaterialPageRoute`. Secondary modules (Khata, Recurring payments) are opened from Settings list rows, and the Home screen links to some of them.
- Recurring Payments: `recurring_payments` table, `RecurringPaymentRepository`, `recurringListProvider`, `RecurringPaymentsScreen`. Its payment actions create real transactions. This feature does not touch any of it.
- UI: Material 3, `context.palette`, `AppText`, `AppSpacing`, `AppCard`, `AppBottomSheet`, `SectionHeader`, `AsyncSection`, light and dark themes.

Design decisions made in these requirements (flagged so they can be challenged):

- A meal's calendar date is stored as a local `YYYY-MM-DD` text value, not an epoch instant, so a meal stays on its date if the device time zone changes. Scheduled and actual times are stored as minutes from midnight on that date. Action timestamps (when a status was changed) are epoch milliseconds.
- Credits are counted in whole meals. The module stores no money amounts.
- A "subscription period" is a user-defined date range with its own allocation. Several periods can exist over time; at most one is active for a given date.

## Glossary

- **Tiffin_Tracker**: The module described in this document, including its screens, providers, repository and database tables.
- **Tiffin_Repository**: The data-access class that reads and writes all Tiffin_Tracker tables.
- **Tiffin_Database**: The existing MyKhata SQLite database file managed by `DatabaseHelper`.
- **Provider_Profile**: The configuration of one tiffin provider: provider name and credit policy.
- **Subscription_Period**: A date range (start date, end date) of one Provider_Profile with a monthly allocation of meal credits.
- **Allocation**: The number of meal credits granted by one Subscription_Period.
- **Weekly_Schedule**: The set of Meal_Slot definitions for each of the seven weekdays, effective from a given date.
- **Schedule_Version**: One saved Weekly_Schedule with an effective-from date. A Schedule_Version applies to dates from its effective-from date until the next Schedule_Version begins.
- **Meal_Slot**: One configured meal on one weekday: name (for example Morning or Evening), scheduled time, enabled flag and display order.
- **Meal_Entry**: One persisted record for one scheduled meal on one date, holding status, scheduled time, actual time and notes.
- **Meal_Status**: One of Pending, Taken, Skipped, Cancelled.
- **Pending**: A Meal_Status meaning the meal has no recorded outcome. A Pending Meal_Entry does not change credits.
- **Taken**: A Meal_Status meaning the meal was received. A Taken Meal_Entry consumes 1 credit.
- **Skipped**: A Meal_Status meaning the meal was not received on the day, recorded after or on the day. A Skipped Meal_Entry preserves credit.
- **Cancelled**: A Meal_Status meaning the meal was cancelled in advance of its date. A Cancelled Meal_Entry preserves credit.
- **Actual_Time**: The time of day the meal was received, stored separately from the scheduled time.
- **Credit_Ledger**: The append-only list of credit movements (grant, consume, restore, carry-forward in, expiry, manual adjustment) from which every balance is derived.
- **Meal_Balance**: Remaining credits for a Subscription_Period, equal to the sum of its Credit_Ledger rows.
- **Credit_Policy**: A Provider_Profile setting that selects one of: carry forward all unused credits, carry forward up to a maximum balance, expire unused credits after a configured number of days, or disable carry-forward.
- **Carried_Forward_Credits**: Credits moved from an earlier Subscription_Period into a later one under the Credit_Policy.
- **Bulk_Skip**: A single user operation that marks the scheduled meals within a date range as Skipped.
- **Bulk_Operation**: The persisted record of one Bulk_Skip, including the Meal_Entry rows it changed and their previous values, so it can be undone.
- **Tiffin_Screen**: The main screen of the module.
- **Calendar_View**: The monthly calendar on the Tiffin_Screen.
- **Day_Detail**: The bottom sheet or screen that lists the meals of one selected date.
- **History_Screen**: The screen listing past Meal_Entry rows and Bulk_Operation rows with filters.
- **Schedule_Settings_Screen**: The screen where Provider_Profile, Subscription_Period and Weekly_Schedule are edited.
- **Backup_Service**: The existing `BackupService` and `DataResetService`.
- **Recurring_Payments_Module**: The existing recurring payments feature (table, repository, provider and screens).

## Requirements

### Requirement 1: Entry point and screen structure

**User Story:** As a user, I want a dedicated Tiffin Tracker screen reachable from the app, so that I can check in a meal in a few taps.

#### Acceptance Criteria

1. THE Tiffin_Tracker SHALL provide a Tiffin_Screen that is opened from a Settings list row in the same manner as the existing Khata and Recurring payments rows.
2. THE Tiffin_Screen SHALL display, from top to bottom: a header, the subscription and balance summary, the monthly statistics cards, the Calendar_View, the meals of the selected date, and the quick actions Taken, Skipped and Bulk Skip.
3. THE Tiffin_Screen SHALL provide navigation to the History_Screen and to the Schedule_Settings_Screen.
4. THE Tiffin_Screen SHALL use Material 3 components with the existing `AppText`, `AppSpacing` and palette tokens in both light and dark themes.
5. THE Tiffin_Screen SHALL contain only elements that read or change Tiffin_Database data or navigate to another Tiffin_Tracker screen.
6. WHEN the Tiffin_Screen opens, THE Tiffin_Screen SHALL select today's local date and display the month that contains it.
7. IF no Provider_Profile exists, THEN THE Tiffin_Screen SHALL display an empty state with one action that opens the Schedule_Settings_Screen to create the Provider_Profile, the first Subscription_Period and the Weekly_Schedule.

### Requirement 2: Subscription overview

**User Story:** As a user, I want a subscription overview, so that I can see consumed against remaining meals at a glance.

#### Acceptance Criteria

1. THE Tiffin_Screen SHALL display the provider name, the current Subscription_Period date range, the Allocation, and the counts of consumed, skipped, pending and available credits, and the Carried_Forward_Credits for the Subscription_Period that contains the selected date.
2. THE Tiffin_Screen SHALL display consumed credits and remaining credits in a single visual element whose consumed and remaining parts are visually distinct.
3. WHEN the selected date is not inside any Subscription_Period, THE Tiffin_Screen SHALL display a message stating that no subscription covers that date and SHALL hide the balance figures.
4. THE Tiffin_Screen SHALL display all counts as whole numbers computed from the Tiffin_Database.
5. FOR the displayed Subscription_Period, THE Tiffin_Screen SHALL display available credits equal to Allocation plus Carried_Forward_Credits minus consumed credits minus expired credits plus manual adjustments.

### Requirement 3: Monthly statistics

**User Story:** As a user, I want monthly statistics, so that I can see how I used the tiffin service this month.

#### Acceptance Criteria

1. THE Tiffin_Screen SHALL display statistics cards for the displayed calendar month showing scheduled meals, taken meals, skipped meals, pending meals, consumption percentage, and remaining balance.
2. THE Tiffin_Tracker SHALL compute scheduled meals for a month as the number of Meal_Entry rows with a date in that month whose status is not Cancelled, plus the number of enabled Meal_Slot occurrences in that month that have no Meal_Entry row.
3. THE Tiffin_Tracker SHALL compute consumption percentage as taken meals divided by scheduled meals, rounded to the nearest whole percent, and SHALL display 0 percent when scheduled meals is 0.
4. WHEN the user changes the displayed month, THE Tiffin_Screen SHALL recompute the statistics for that month.
5. WHEN any Meal_Entry changes, THE Tiffin_Screen SHALL update the statistics and the subscription overview without a manual refresh.

### Requirement 4: Monthly calendar

**User Story:** As a user, I want an interactive monthly calendar, so that I can see and open any day's meals.

#### Acceptance Criteria

1. THE Calendar_View SHALL display one month as a grid of weekdays with previous-month and next-month controls.
2. THE Calendar_View SHALL visually highlight today's date.
3. THE Calendar_View SHALL visually highlight the selected date differently from today's date.
4. THE Calendar_View SHALL display, for each date, one compact indicator per Meal_Slot scheduled on that date, ordered by scheduled time, with the indicator for each Meal_Slot distinguishable by slot (for example Morning and Evening).
5. THE Calendar_View SHALL render each indicator with a visual state that distinguishes Taken, Skipped, Pending and Cancelled in light and dark themes, using a shape or icon in addition to color.
6. THE Calendar_View SHALL derive the number of indicators for each date from the Weekly_Schedule effective on that date, so that dates with one meal show one indicator and dates with two or more meals show that many.
7. WHERE a date has Meal_Entry rows, THE Calendar_View SHALL derive the indicators for that date from those rows instead of from the current Weekly_Schedule.
8. THE Calendar_View SHALL allow navigation to any past month and any future month.
9. WHEN the user displays a future date, THE Calendar_View SHALL display that date's meals as Pending according to the Weekly_Schedule effective on that date, without writing Meal_Entry rows.
10. WHEN the user taps a date, THE Tiffin_Screen SHALL select that date and open its Day_Detail.
11. WHEN the Weekly_Schedule has no enabled Meal_Slot on a date, THE Calendar_View SHALL display that date with no indicators.

### Requirement 5: Weekly schedule configuration

**User Story:** As a user, I want a different meal schedule for each weekday, so that the app matches what my provider actually delivers.

#### Acceptance Criteria

1. THE Schedule_Settings_Screen SHALL let the user configure a separate list of Meal_Slot rows for each of the seven weekdays.
2. THE Schedule_Settings_Screen SHALL let the user add Meal_Slot rows to a weekday, giving zero, one, two or more meals per weekday.
3. THE Schedule_Settings_Screen SHALL let the user set a custom name, a scheduled time and an enabled flag on each Meal_Slot, and SHALL let the user remove a Meal_Slot.
4. THE Schedule_Settings_Screen SHALL let the user copy the Meal_Slot rows of one weekday to any selected set of other weekdays in one action.
5. THE Tiffin_Tracker SHALL create a new Weekly_Schedule with no Meal_Slot rows until the user adds them, and SHALL NOT insert default meal names, times or counts.
6. WHEN the user saves schedule edits, THE Tiffin_Repository SHALL store them as a new Schedule_Version with an effective-from date chosen by the user, defaulting to today's local date.
7. WHEN a new Schedule_Version is saved, THE Tiffin_Repository SHALL leave every existing Meal_Entry row, including its scheduled time and slot name, unchanged.
8. THE Tiffin_Repository SHALL store on each Meal_Entry the slot name and scheduled time that applied when the Meal_Entry was created.
9. IF the user enters two Meal_Slot rows with the same name on the same weekday in one Schedule_Version, THEN THE Schedule_Settings_Screen SHALL reject the save and identify the weekday and name.
10. IF the user saves a Meal_Slot with an empty name, THEN THE Schedule_Settings_Screen SHALL reject the save and identify the Meal_Slot.

### Requirement 6: Daily meal tracking

**User Story:** As a user, I want to open a date and mark each meal quickly, so that daily check-in takes minimal taps.

#### Acceptance Criteria

1. WHEN the Day_Detail opens for a date, THE Day_Detail SHALL list each meal of that date with its slot name, scheduled time, actual time, current status, and the actions Taken, Skipped and Cancelled.
2. WHEN the user chooses Taken for a meal, THE Tiffin_Repository SHALL set the status to Taken, store the Actual_Time, store the action timestamp, and append a consume row of -1 credit to the Credit_Ledger, in one transaction.
3. WHEN the user chooses Skipped for a meal, THE Tiffin_Repository SHALL set the status to Skipped, store the optional reason and the action timestamp, and leave credits unchanged.
4. WHEN the user chooses Cancelled for a meal, THE Tiffin_Repository SHALL set the status to Cancelled, store the optional reason and the cancellation timestamp, and leave credits unchanged.
5. THE Day_Detail SHALL apply Taken, Skipped and Cancelled without a confirmation dialog.
6. WHEN the user changes the status of a Meal_Entry from any status to any other status, THE Tiffin_Repository SHALL apply the change and recompute the Meal_Balance in the same transaction.
7. WHEN a Meal_Entry changes from Taken to another status, THE Tiffin_Repository SHALL append a restore row of +1 credit to the Credit_Ledger and SHALL clear the Actual_Time only when the user confirms clearing it.
8. WHEN the user chooses Taken for a meal on a date and slot that has no Meal_Entry row, THE Tiffin_Repository SHALL create the Meal_Entry row from the Weekly_Schedule effective on that date.
9. THE Tiffin_Repository SHALL allow at most one Meal_Entry per Provider_Profile, date and slot, enforced by a database unique constraint.
10. IF a requested status change would write a second Meal_Entry for the same Provider_Profile, date and slot, THEN THE Tiffin_Repository SHALL update the existing row instead of inserting.
11. IF the Meal_Balance would become negative after marking a meal Taken, THEN THE Tiffin_Repository SHALL still record the meal as Taken and THE Tiffin_Screen SHALL display the balance as negative.
12. THE Day_Detail SHALL let the user mark Pending a Meal_Entry whose status is Taken, Skipped or Cancelled.

### Requirement 7: Actual time recording

**User Story:** As a user, I want to record when the tiffin actually arrived, so that I can see how it compares to the scheduled time.

#### Acceptance Criteria

1. WHEN the user chooses Taken, THE Tiffin_Screen SHALL record the current local time as the Actual_Time without opening a time picker.
2. THE Day_Detail SHALL let the user change the Actual_Time of a Taken Meal_Entry using a time picker.
3. THE Tiffin_Repository SHALL store the scheduled time and the Actual_Time in separate columns.
4. WHEN the user edits the reason or any field other than the Actual_Time, THE Tiffin_Repository SHALL leave the Actual_Time unchanged.
5. WHILE a Meal_Entry is Taken, THE Day_Detail SHALL display the difference between the Actual_Time and the scheduled time in minutes, labelled as early or late.
6. THE Tiffin_Repository SHALL store no Actual_Time for a Skipped, Cancelled or Pending Meal_Entry.
7. WHEN the user chooses Taken for a meal whose date is before today, THE Day_Detail SHALL open the time picker, with the scheduled time as the initial value, instead of recording the current time.
8. WHEN the user chooses Taken for a meal whose date is after today, THE Day_Detail SHALL reject the action and display a message stating that future meals cannot be marked Taken.

### Requirement 8: Bulk skip and vacation mode

**User Story:** As a user, I want to skip many days at once, so that I can record a holiday in one step.

#### Acceptance Criteria

1. THE Tiffin_Screen SHALL provide a Bulk Skip action that asks for a start date, an end date and a meal scope.
2. THE Bulk Skip action SHALL offer the meal scopes: all meals, one named slot (for example Morning only or Evening only), and a user-chosen set of slots.
3. THE Bulk Skip action SHALL accept an optional reason.
4. WHEN the user has entered a valid range and scope, THE Bulk Skip action SHALL display a preview that lists the affected dates and the total number of meals before the user confirms.
5. THE Tiffin_Tracker SHALL determine the meals affected on each date from the Weekly_Schedule effective on that date, so that a date with one meal yields one meal and a date with no meals yields none.
6. WHEN the user confirms, THE Tiffin_Repository SHALL, in one transaction, create or update the Meal_Entry rows for the affected meals as Skipped, store the reason and action timestamp, and store one Bulk_Operation record that references each changed Meal_Entry and its previous status, Actual_Time and reason.
7. THE Tiffin_Repository SHALL leave credits unchanged when applying a Bulk_Skip to Pending, Skipped or Cancelled meals.
8. IF the range contains a Taken Meal_Entry, THEN THE Bulk Skip action SHALL list the Taken meals in the preview and SHALL require explicit confirmation before overwriting them, and THE Tiffin_Repository SHALL append restore rows to the Credit_Ledger for each overwritten Taken meal.
9. IF the user declines to overwrite Taken meals, THEN THE Tiffin_Repository SHALL apply the Bulk_Skip to all other affected meals and leave the Taken meals unchanged.
10. IF the end date is before the start date, THEN THE Bulk Skip action SHALL reject the input and display a message stating that the end date must not be before the start date.
11. IF the range and scope select zero meals, THEN THE Bulk Skip action SHALL disable confirmation and display that no meals are affected.
12. WHEN the user undoes a Bulk_Operation, THE Tiffin_Repository SHALL, in one transaction, restore each referenced Meal_Entry to its stored previous status, Actual_Time and reason, append the matching Credit_Ledger rows, and mark the Bulk_Operation as undone.
13. IF a Meal_Entry referenced by a Bulk_Operation was changed after the Bulk_Operation was applied, THEN THE Tiffin_Repository SHALL leave that Meal_Entry unchanged on undo and THE Tiffin_Screen SHALL report the number of entries left unchanged.
14. THE Day_Detail SHALL let the user edit any Meal_Entry created by a Bulk_Skip individually.
15. THE Tiffin_Repository SHALL create a Meal_Entry only for a meal in the Weekly_Schedule effective on its date, and SHALL create no Meal_Entry for a slot that the schedule does not define on that date.

### Requirement 9: Meal credits and Credit_Ledger

**User Story:** As a user, I want an accurate meal balance, so that I know how many meals I have left.

#### Acceptance Criteria

1. THE Tiffin_Screen SHALL display a Meal Balance section showing Allocation, consumed, skipped and remaining credits, so that Allocation 60, consumed 35, skipped 10 and Cancelled 0 yields remaining 25.
2. THE Tiffin_Repository SHALL compute remaining credits as the sum of the Credit_Ledger rows of the Subscription_Period, and SHALL NOT subtract Skipped, Cancelled or Pending meals.
3. WHEN a Subscription_Period is created, THE Tiffin_Repository SHALL append a grant row equal to its Allocation to the Credit_Ledger.
4. WHEN the user changes the Allocation of a Subscription_Period, THE Tiffin_Repository SHALL append an adjustment row equal to the difference and SHALL leave earlier Credit_Ledger rows unchanged.
5. THE Tiffin_Repository SHALL give every Credit_Ledger row an entry type, a signed whole-number amount, a Subscription_Period reference, an optional Meal_Entry reference, a date, and a creation timestamp.
6. THE Tiffin_Repository SHALL change the Credit_Ledger only by appending rows, except when a Meal_Entry or Bulk_Operation is deleted or an entire Subscription_Period is deleted.
7. THE Tiffin_Repository SHALL keep at most one active consume row for each Meal_Entry, so that repeated Taken to Taken edits do not deduct twice.
8. THE Tiffin_Tracker SHALL keep credits independent of payment status and SHALL create no transaction, expense, income or balance adjustment in any payment table.
9. THE Tiffin_Tracker SHALL keep unused credits of a Subscription_Period available after the calendar month ends and until the end of that Subscription_Period.
10. WHEN a Meal_Entry in a past Subscription_Period is edited, THE Tiffin_Repository SHALL recompute the balance of that Subscription_Period and of every later Subscription_Period that received Carried_Forward_Credits from it.
11. THE Tiffin_Tracker SHALL give the same Meal_Balance when computed from the Credit_Ledger as when derived from the count of Taken Meal_Entry rows plus grants, adjustments, carry-forwards and expiries.

### Requirement 10: Credit policies, carry-forward and expiry

**User Story:** As a user, I want to set how unused credits are handled, so that the balance matches my provider's rules.

#### Acceptance Criteria

1. THE Schedule_Settings_Screen SHALL let the user choose one Credit_Policy per Provider_Profile from: carry forward all unused credits, carry forward up to a maximum balance, expire unused credits after a configured number of days, and disable carry-forward.
2. WHERE the Credit_Policy is carry forward up to a maximum balance, THE Schedule_Settings_Screen SHALL require a maximum balance of at least 1.
3. WHERE the Credit_Policy is expire after a configured number of days, THE Schedule_Settings_Screen SHALL require a number of days of at least 1.
4. WHEN a new Subscription_Period starts under a carry-forward policy, THE Tiffin_Repository SHALL append a carry-out row to the earlier Subscription_Period and a carry-forward-in row to the new one, each equal to the carried amount, in one transaction.
5. WHERE the Credit_Policy is carry forward up to a maximum balance, THE Tiffin_Repository SHALL carry the lesser of the unused credits and the maximum balance.
6. WHERE the Credit_Policy is disable carry-forward, THE Tiffin_Repository SHALL carry no credits and SHALL leave the unused credits of the earlier Subscription_Period unchanged in its Credit_Ledger.
7. WHERE the Credit_Policy is expire after a configured number of days, THE Tiffin_Repository SHALL append an expiry row for unused credits whose Subscription_Period ended more than the configured number of days earlier, and SHALL record the date of the expiry.
8. WHEN a new Subscription_Period starts, THE Tiffin_Repository SHALL leave every Credit_Ledger row of earlier Subscription_Period rows unchanged except for the carry-out row.
9. WHEN a Provider_Profile changes its Credit_Policy, THE Tiffin_Repository SHALL apply the new policy only to Subscription_Period rows that start after the change.
10. IF a new Subscription_Period overlaps the date range of an existing Subscription_Period of the same Provider_Profile, THEN THE Schedule_Settings_Screen SHALL reject the save and display the conflicting range.
11. WHEN a past Meal_Entry is edited so that the unused credits of an earlier Subscription_Period change, THE Tiffin_Repository SHALL recompute the carry-forward amount of the following Subscription_Period using the Credit_Policy in force when it started.

### Requirement 11: History and corrections

**User Story:** As a user, I want a history of meals, so that I can review and correct past records.

#### Acceptance Criteria

1. THE History_Screen SHALL list Meal_Entry rows grouped by month and then by day, newest first.
2. THE History_Screen SHALL display for each Meal_Entry the date, slot name, scheduled time, status, Actual_Time when present, and reason when present.
3. THE History_Screen SHALL provide filters by month, by date range, by Meal_Status, and by slot name, and SHALL combine filters with logical AND.
4. THE History_Screen SHALL list Bulk_Operation records with their date range, scope, reason, affected-meal count, and undone state.
5. WHEN the user opens a Meal_Entry from the History_Screen, THE History_Screen SHALL open the Day_Detail for that date, allowing the status, Actual_Time and reason to be corrected.
6. THE History_Screen SHALL keep displaying Meal_Entry rows with the slot name and scheduled time they were created with after the Weekly_Schedule changes.
7. IF no Meal_Entry matches the active filters, THEN THE History_Screen SHALL display an empty state with an action that clears the filters.
8. THE History_Screen SHALL load Meal_Entry rows in pages of a fixed size so that opening it does not read the whole table.

### Requirement 12: Subscription period and provider management

**User Story:** As a user, I want to manage my provider and subscription periods, so that allocations are tracked per period.

#### Acceptance Criteria

1. THE Schedule_Settings_Screen SHALL let the user create and edit a Provider_Profile with a provider name.
2. THE Schedule_Settings_Screen SHALL let the user create a Subscription_Period with a start date, an end date and an Allocation of at least 0.
3. IF the end date of a Subscription_Period is before its start date, THEN THE Schedule_Settings_Screen SHALL reject the save and display a message stating that the end date must not be before the start date.
4. WHEN the user edits the start or end date of a Subscription_Period that has Meal_Entry rows outside the new range, THE Schedule_Settings_Screen SHALL reject the edit and display the number of Meal_Entry rows outside the range.
5. WHEN the user deletes a Subscription_Period that has Meal_Entry rows, THE Schedule_Settings_Screen SHALL ask for confirmation stating the number of Meal_Entry rows that will be deleted.
6. WHEN the user confirms deleting a Subscription_Period, THE Tiffin_Repository SHALL delete its Meal_Entry, Credit_Ledger and Bulk_Operation rows and the Subscription_Period itself in one transaction.
7. THE Tiffin_Tracker SHALL associate each Meal_Entry with the Subscription_Period that contains its date.

### Requirement 13: Persistence, schema and migration

**User Story:** As a developer, I want the data model to follow the existing database conventions, so that migrations and backups keep working.

#### Acceptance Criteria

1. THE Tiffin_Tracker SHALL store all of its data in the Tiffin_Database and SHALL add no other database, file store or state management library.
2. THE Tiffin_Tracker SHALL define tables for provider and credit-policy configuration, Schedule_Version rows, Meal_Slot rows, Meal_Entry rows, Credit_Ledger rows, Bulk_Operation rows with their per-entry change rows, and Subscription_Period rows with their Allocation.
3. THE Tiffin_Tracker SHALL give every table a TEXT primary key generated with the `uuid` package, except where a child table is keyed by a composite of its parent keys.
4. THE Tiffin_Tracker SHALL declare foreign keys between the Tiffin_Tracker tables, declare a unique constraint on (provider, date, slot) for Meal_Entry, and declare indexes for date, status, Subscription_Period and Bulk_Operation lookups.
5. THE Tiffin_Tracker SHALL store dates as local `YYYY-MM-DD` text, times of day as integer minutes from midnight, and action timestamps as integer epoch milliseconds.
6. THE Tiffin_Tracker SHALL declare CHECK constraints so that the Meal_Status is one of the four values, minutes from midnight are 0 to 1439, and an Actual_Time is present only when the status is Taken.
7. WHEN the Tiffin_Database is opened at a schema version below 9, THE `DatabaseMigrations` SHALL create the Tiffin_Tracker tables and indexes in the existing upgrade transaction, using `IF NOT EXISTS`, and SHALL leave all existing tables and rows unchanged.
8. WHEN a new database is created, THE `DatabaseHelper` SHALL create the Tiffin_Tracker tables and indexes in `_onCreate`, and `DatabaseHelper.schemaVersion` SHALL be 9.
9. THE Tiffin_Repository SHALL perform every write that changes more than one row inside one database transaction, and SHALL write no log entries from within that transaction.
10. IF a transaction in the Tiffin_Repository fails, THEN THE Tiffin_Repository SHALL leave all Tiffin_Tracker tables unchanged and SHALL return the error to the caller.
11. THE Tiffin_Tracker SHALL expose its data through Riverpod providers that follow the existing repository-provider and `StateNotifier` or `AsyncValue` patterns, with no change to existing providers except adding invalidation to `refreshAllAppData`.

### Requirement 14: Backup, restore and reset

**User Story:** As a user, I want tiffin data included in backups and resets, so that I do not lose it or find stale rows.

#### Acceptance Criteria

1. WHEN the Backup_Service creates a backup, THE backup SHALL contain all Tiffin_Tracker tables because they reside in the Tiffin_Database snapshot.
2. WHEN the Backup_Service restores a backup made at schema version 9, THE Tiffin_Tracker SHALL show the same Meal_Entry, Credit_Ledger, schedule, Subscription_Period and Bulk_Operation data as at backup time.
3. WHEN the Backup_Service restores a backup made at a schema version below 9, THE `DatabaseMigrations` SHALL create empty Tiffin_Tracker tables and THE Tiffin_Screen SHALL display the empty state.
4. WHEN a restore completes, THE `refreshAllAppData` function SHALL invalidate and reload the Tiffin_Tracker providers.
5. WHEN the user deletes all data, THE `DatabaseHelper.deleteAllUserData` method SHALL delete all Tiffin_Tracker rows, children before parents, in the same transaction as the existing tables.
6. WHEN the user deletes all data, THE reset confirmation text SHALL list tiffin data among the data erased.
7. THE Backup_Service SHALL require no change other than any list of table names it validates.

### Requirement 15: Independence from Recurring Payments

**User Story:** As a user, I want tiffin consumption and tiffin payment tracking to stay separate, so that one cannot corrupt the other.

#### Acceptance Criteria

1. THE Tiffin_Tracker SHALL NOT modify, import, or call code of the Recurring_Payments_Module.
2. THE Tiffin_Tracker SHALL provide no payment, billing or reminder screen.
3. THE Tiffin_Tracker SHALL NOT read or write the `recurring_payments`, `transactions`, `accounts` or `balance_adjustments` tables.
4. WHEN a Meal_Entry changes, THE Tiffin_Tracker SHALL leave every row of the `recurring_payments` and `transactions` tables unchanged.
5. WHEN a recurring payment action is performed in the Recurring_Payments_Module, THE Tiffin_Tracker SHALL leave every Credit_Ledger row unchanged.

### Requirement 16: Statistics and balance accuracy after changes

**User Story:** As a user, I want every figure to stay correct after I edit anything, so that I can trust the numbers.

#### Acceptance Criteria

1. WHEN a Meal_Entry status changes between any two of Pending, Taken, Skipped and Cancelled, THE Tiffin_Repository SHALL leave the Meal_Balance equal to Allocation plus grants, adjustments and carry-forward-in minus carry-out and expiries minus the number of Taken Meal_Entry rows.
2. WHEN a Meal_Entry changes status N times in sequence, THE Meal_Balance SHALL depend only on the final set of Taken Meal_Entry rows.
3. WHEN a Weekly_Schedule change takes effect, THE Tiffin_Repository SHALL leave the Meal_Balance and the monthly statistics for dates before the effective-from date unchanged.
4. WHEN the Allocation changes, THE Tiffin_Repository SHALL leave consumed and skipped counts unchanged.
5. WHEN a Bulk_Operation is applied and then undone, THE Tiffin_Repository SHALL leave every Meal_Entry status, Actual_Time, reason and the Meal_Balance equal to the values before the Bulk_Operation, provided no Meal_Entry was edited in between.
6. IF a Meal_Entry exists for a slot that the Weekly_Schedule no longer defines on its date, THEN THE Tiffin_Tracker SHALL keep counting that Meal_Entry in statistics and history.
7. WHEN a restore completes, THE Tiffin_Screen SHALL display balances equal to the Credit_Ledger totals in the restored database.

### Requirement 17: Automated tests

**User Story:** As a developer, I want automated tests for the module, so that regressions are caught.

#### Acceptance Criteria

1. THE Tiffin_Tracker SHALL include unit tests for schedule configuration, including weekday-specific schedules, a weekend with one meal, and mixed meal counts.
2. THE Tiffin_Tracker SHALL include unit tests for every status transition among Pending, Taken, Skipped and Cancelled, checking the Meal_Balance after each.
3. THE Tiffin_Tracker SHALL include unit tests for Actual_Time recording and for preservation of the Actual_Time when other fields are edited.
4. THE Tiffin_Tracker SHALL include unit tests for Bulk_Skip across weekdays with differing schedules, protection of Taken meals, and undo.
5. THE Tiffin_Tracker SHALL include unit tests for credit calculations, each Credit_Policy, carry-forward, expiry, and historical recalculation after editing an old entry.
6. THE Tiffin_Tracker SHALL include a test that a Schedule_Version change leaves earlier Meal_Entry rows unchanged.
7. THE Tiffin_Tracker SHALL include a migration test from schema version 8 to 9 that checks existing data is preserved and the new tables exist.
8. THE Tiffin_Tracker SHALL include a backup and restore test that checks Tiffin_Tracker data survives a round trip and that a version 8 backup restores with empty Tiffin_Tracker tables.
9. THE Tiffin_Tracker SHALL include a test that the duplicate-entry unique constraint rejects a second Meal_Entry for the same Provider_Profile, date and slot.
10. THE Tiffin_Tracker SHALL include widget tests for the Calendar_View showing different indicator counts on weekdays and weekends, and for the Day_Detail quick actions.
11. WHEN the new tests and the existing test suite run, THE existing tests SHALL pass without modification, other than updating any assertion that hardcodes schema version 8 or the reset-text wording.
12. FOR ALL valid Meal_Entry change sequences, THE test suite SHALL check the Credit_Ledger invariant that the Meal_Balance equals the grants, adjustments, carry-forwards and expiries minus the count of Taken Meal_Entry rows, using generated sequences.
