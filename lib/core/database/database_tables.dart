class DatabaseTables {
  static const String createAccountsTable = '''
    CREATE TABLE accounts (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      current_balance INTEGER NOT NULL,
      initial_balance INTEGER NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1,
      is_primary INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''';

  /// At most one account can have is_primary = 1 (enforced by the database,
  /// not just by app code).
  static const String createPrimaryAccountIndex =
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_accounts_single_primary '
      'ON accounts(is_primary) WHERE is_primary = 1;';

  static const String createCategoriesTable = '''
    CREATE TABLE categories (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      icon TEXT NOT NULL,
      color INTEGER NOT NULL,
      type TEXT NOT NULL,
      is_default INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    );
  ''';

  static const String createCategoryRulesTable = '''
    CREATE TABLE category_rules (
      id TEXT PRIMARY KEY,
      keyword TEXT NOT NULL UNIQUE,
      category_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE CASCADE
    );
  ''';

  static const String createTagsTable = '''
    CREATE TABLE tags (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL UNIQUE COLLATE NOCASE
    );
  ''';

  static const String createTransactionsTable = '''
    CREATE TABLE transactions (
      id TEXT PRIMARY KEY,
      type TEXT NOT NULL,
      amount INTEGER NOT NULL,
      description TEXT NOT NULL,
      category_id TEXT,
      payment_method TEXT NOT NULL,
      account_id TEXT NOT NULL,
      destination_account_id TEXT,
      date INTEGER NOT NULL,
      note TEXT,
      latitude REAL,
      longitude REAL,
      location_name TEXT,
      source TEXT NOT NULL DEFAULT 'manual',
      status TEXT NOT NULL DEFAULT 'confirmed',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER,
      recurring_payment_id TEXT,
      sms_message_id TEXT,
      external_reference TEXT,
      duplicate_status TEXT,
      FOREIGN KEY (account_id) REFERENCES accounts(id),
      FOREIGN KEY (destination_account_id) REFERENCES accounts(id),
      FOREIGN KEY (category_id) REFERENCES categories(id)
    );
  ''';

  static const String createTransactionTagsTable = '''
    CREATE TABLE transaction_tags (
      transaction_id TEXT NOT NULL,
      tag_id TEXT NOT NULL,
      PRIMARY KEY (transaction_id, tag_id),
      FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE CASCADE,
      FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
    );
  ''';

  static const String createTransactionSplitsTable = '''
    CREATE TABLE transaction_splits (
      id TEXT PRIMARY KEY,
      transaction_id TEXT NOT NULL,
      category_id TEXT NOT NULL,
      amount INTEGER NOT NULL,
      note TEXT,
      FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE CASCADE,
      FOREIGN KEY (category_id) REFERENCES categories(id)
    );
  ''';

  static const String createReceiptsTable = '''
    CREATE TABLE receipts (
      id TEXT PRIMARY KEY,
      transaction_id TEXT NOT NULL,
      file_path TEXT NOT NULL,
      thumbnail_path TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE CASCADE
    );
  ''';

  static const String createBudgetsTable = '''
    CREATE TABLE budgets (
      id TEXT PRIMARY KEY,
      category_id TEXT NOT NULL,
      period TEXT NOT NULL,
      amount INTEGER NOT NULL,
      start_date INTEGER NOT NULL,
      end_date INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (category_id) REFERENCES categories(id)
    );
  ''';

  static const String createRecurringPaymentsTable = '''
    CREATE TABLE recurring_payments (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      amount INTEGER NOT NULL,
      category_id TEXT NOT NULL,
      account_id TEXT NOT NULL,
      payment_method TEXT NOT NULL,
      frequency TEXT NOT NULL,
      next_due_date INTEGER NOT NULL,
      is_active INTEGER NOT NULL DEFAULT 1,
      note TEXT,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (category_id) REFERENCES categories(id),
      FOREIGN KEY (account_id) REFERENCES accounts(id)
    );
  ''';

  static const String createSmsReviewQueueTable = '''
    CREATE TABLE sms_review_queue (
      id TEXT PRIMARY KEY,
      raw_sms TEXT NOT NULL,
      sender TEXT NOT NULL,
      amount INTEGER NOT NULL,
      direction TEXT NOT NULL,
      merchant TEXT,
      bank_name TEXT,
      account_ref TEXT,
      date INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'detected',
      reference_id TEXT,
      sms_message_id TEXT,
      latitude REAL,
      longitude REAL,
      location_name TEXT,
      created_at INTEGER NOT NULL
    );
  ''';

  static const String createBalanceAdjustmentsTable = '''
    CREATE TABLE balance_adjustments (
      id TEXT PRIMARY KEY,
      account_id TEXT NOT NULL,
      previous_balance INTEGER NOT NULL,
      new_balance INTEGER NOT NULL,
      adjustment_amount INTEGER NOT NULL,
      reason TEXT,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (account_id) REFERENCES accounts(id)
    );
  ''';

  // Local diagnostic log (Settings > Logs). `level` and `category` hold the
  // stable values of LogLevel / LogCategory. `category` has a default so rows
  // written without one (older code, tests) stay valid.
  static const String createAppLogsTable = '''
    CREATE TABLE IF NOT EXISTS app_logs (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      timestamp INTEGER NOT NULL,
      level TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'app',
      message TEXT NOT NULL,
      details TEXT,
      error TEXT,
      stack_trace TEXT
    );
  ''';

  static const List<String> createAppLogIndexes = [
    'CREATE INDEX IF NOT EXISTS idx_app_logs_time ON app_logs(timestamp DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_app_logs_level ON app_logs(level, timestamp DESC);',
    'CREATE INDEX IF NOT EXISTS idx_app_logs_category ON app_logs(category, timestamp DESC);',
  ];

  static const String createFtsTable = '''
    CREATE VIRTUAL TABLE IF NOT EXISTS transactions_fts USING fts5(
      id UNINDEXED,
      description,
      note,
      payment_method,
      tokenize='unicode61'
    );
  ''';

  static const String createFtsTriggerInsert = '''
    CREATE TRIGGER IF NOT EXISTS tx_fts_ai AFTER INSERT ON transactions BEGIN
      INSERT INTO transactions_fts(id, description, note, payment_method)
      VALUES (
        new.id,
        new.description,
        coalesce(new.note, ''),
        new.payment_method
      );
    END;
  ''';

  static const String createFtsTriggerDelete = '''
    CREATE TRIGGER IF NOT EXISTS tx_fts_ad AFTER DELETE ON transactions BEGIN
      DELETE FROM transactions_fts WHERE id = old.id;
    END;
  ''';

  static const String createFtsTriggerUpdate = '''
    CREATE TRIGGER IF NOT EXISTS tx_fts_au AFTER UPDATE ON transactions BEGIN
      DELETE FROM transactions_fts WHERE id = old.id;
      INSERT INTO transactions_fts(id, description, note, payment_method)
      VALUES (
        new.id,
        new.description,
        coalesce(new.note, ''),
        new.payment_method
      );
    END;
  ''';

  static const String createKhataPeopleTable = '''
    CREATE TABLE IF NOT EXISTS khata_people (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      phone TEXT,
      notes TEXT,
      contact_id TEXT,
      lookup_key TEXT,
      source TEXT NOT NULL DEFAULT 'manual',
      is_archived INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''';

  static const String createKhataEntriesTable = '''
    CREATE TABLE IF NOT EXISTS khata_entries (
      id TEXT PRIMARY KEY,
      person_id TEXT NOT NULL,
      type TEXT NOT NULL,
      amount INTEGER NOT NULL,
      sign INTEGER NOT NULL DEFAULT 1,
      date INTEGER NOT NULL,
      notes TEXT,
      due_date INTEGER,
      account_id TEXT,
      is_settled INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      split_id TEXT,
      FOREIGN KEY (person_id) REFERENCES khata_people(id) ON DELETE CASCADE,
      FOREIGN KEY (account_id) REFERENCES accounts(id) ON DELETE SET NULL,
      FOREIGN KEY (split_id) REFERENCES expense_splits(id) ON DELETE CASCADE
    );
  ''';

  static const String createExpenseGroupsTable = '''
    CREATE TABLE IF NOT EXISTS expense_groups (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      description TEXT,
      icon TEXT,
      color TEXT,
      is_archived INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
  ''';

  static const String createGroupMembersTable = '''
    CREATE TABLE IF NOT EXISTS group_members (
      id TEXT PRIMARY KEY,
      group_id TEXT NOT NULL,
      person_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (group_id) REFERENCES expense_groups(id) ON DELETE CASCADE,
      FOREIGN KEY (person_id) REFERENCES khata_people(id) ON DELETE CASCADE,
      UNIQUE(group_id, person_id)
    );
  ''';

  static const String createExpenseSplitsTable = '''
    CREATE TABLE IF NOT EXISTS expense_splits (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      total_amount INTEGER NOT NULL,
      payer_type TEXT NOT NULL DEFAULT 'user',
      payer_person_id TEXT,
      group_id TEXT,
      split_mode TEXT NOT NULL,
      date INTEGER NOT NULL,
      transaction_id TEXT,
      notes TEXT,
      is_settled INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (group_id) REFERENCES expense_groups(id) ON DELETE SET NULL,
      FOREIGN KEY (payer_person_id) REFERENCES khata_people(id) ON DELETE SET NULL,
      FOREIGN KEY (transaction_id) REFERENCES transactions(id) ON DELETE SET NULL
    );
  ''';

  static const String createSplitParticipantsTable = '''
    CREATE TABLE IF NOT EXISTS split_participants (
      id TEXT PRIMARY KEY,
      split_id TEXT NOT NULL,
      person_id TEXT,
      is_payer INTEGER NOT NULL DEFAULT 0,
      is_user INTEGER NOT NULL DEFAULT 0,
      person_name TEXT NOT NULL,
      person_phone TEXT,
      share_value REAL NOT NULL,
      allocated_amount INTEGER NOT NULL,
      is_settled INTEGER NOT NULL DEFAULT 0,
      notes TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (split_id) REFERENCES expense_splits(id) ON DELETE CASCADE,
      FOREIGN KEY (person_id) REFERENCES khata_people(id) ON DELETE SET NULL
    );
  ''';

  static const List<String> createKhataIndexes = [
    'CREATE INDEX IF NOT EXISTS idx_khata_people_archived ON khata_people(is_archived, name);',
    'CREATE INDEX IF NOT EXISTS idx_khata_people_contact ON khata_people(contact_id);',
    'CREATE INDEX IF NOT EXISTS idx_khata_entries_person ON khata_entries(person_id, date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_khata_entries_account ON khata_entries(account_id);',
    'CREATE INDEX IF NOT EXISTS idx_khata_entries_type ON khata_entries(type);',
  ];

  static const List<String> createExpenseGroupAndSplitIndexes = [
    'CREATE INDEX IF NOT EXISTS idx_group_members_group ON group_members(group_id);',
    'CREATE INDEX IF NOT EXISTS idx_group_members_person ON group_members(person_id);',
    'CREATE INDEX IF NOT EXISTS idx_expense_splits_group ON expense_splits(group_id);',
    'CREATE INDEX IF NOT EXISTS idx_expense_splits_date ON expense_splits(date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_expense_splits_tx ON expense_splits(transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_split_participants_split ON split_participants(split_id);',
    'CREATE INDEX IF NOT EXISTS idx_split_participants_person ON split_participants(person_id);',
  ];

  /// Columns that hold money as integer paise since v8, per table, with the
  /// CREATE statement each table is rebuilt from. `split_participants.
  /// share_value` is a percentage, share count or amount by split mode, so it
  /// stays REAL. Latitude and longitude stay REAL.
  static const Map<String, ({String ddl, List<String> moneyColumns})>
  moneyTables = {
    'accounts': (
      ddl: createAccountsTable,
      moneyColumns: ['current_balance', 'initial_balance'],
    ),
    'transactions': (ddl: createTransactionsTable, moneyColumns: ['amount']),
    'transaction_splits': (
      ddl: createTransactionSplitsTable,
      moneyColumns: ['amount'],
    ),
    'budgets': (ddl: createBudgetsTable, moneyColumns: ['amount']),
    'recurring_payments': (
      ddl: createRecurringPaymentsTable,
      moneyColumns: ['amount'],
    ),
    'sms_review_queue': (
      ddl: createSmsReviewQueueTable,
      moneyColumns: ['amount'],
    ),
    'balance_adjustments': (
      ddl: createBalanceAdjustmentsTable,
      moneyColumns: ['previous_balance', 'new_balance', 'adjustment_amount'],
    ),
    'khata_entries': (ddl: createKhataEntriesTable, moneyColumns: ['amount']),
    'expense_splits': (
      ddl: createExpenseSplitsTable,
      moneyColumns: ['total_amount'],
    ),
    'split_participants': (
      ddl: createSplitParticipantsTable,
      moneyColumns: ['allocated_amount'],
    ),
  };

  static const List<String> ftsStatements = [
    createFtsTable,
    createFtsTriggerInsert,
    createFtsTriggerDelete,
    createFtsTriggerUpdate,
  ];

  /// Repopulates the FTS table from `transactions`. The FTS table stores its
  /// own copy of the text, so FTS5's 'rebuild' command would not resync it.
  static const List<String> rebuildFtsStatements = [
    'DELETE FROM transactions_fts;',
    "INSERT INTO transactions_fts(id, description, note, payment_method) "
        "SELECT id, description, coalesce(note, ''), payment_method "
        'FROM transactions;',
  ];

  /// Indexes removed in v7: `idx_tx_deleted` is a prefix of
  /// `idx_tx_active_date_id`, and `category_rules.keyword` is already UNIQUE.
  static const List<String> droppedIndexes = [
    'idx_tx_deleted',
    'idx_cat_rules_kw',
  ];

  static const List<String> createIndexes = [
    // Optimal Composite Index covering (deleted_at, date DESC, id DESC) for keyset pagination & queries
    'CREATE INDEX IF NOT EXISTS idx_tx_active_date_id ON transactions(deleted_at, date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_history_cover ON transactions(deleted_at, date DESC, id DESC, amount, type, category_id, account_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_amount_sort ON transactions(deleted_at, amount DESC, date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_title_sort ON transactions(deleted_at, description ASC, date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_date_del ON transactions(date DESC, deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_tx_type_del ON transactions(type, deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_tx_type_del_date ON transactions(type, deleted_at, date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_account ON transactions(account_id, deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_tx_acc_date ON transactions(account_id, deleted_at, date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_category ON transactions(category_id, deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_tx_cat_date ON transactions(category_id, deleted_at, date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_payment ON transactions(payment_method, deleted_at);',
    'CREATE INDEX IF NOT EXISTS idx_tx_sms ON transactions(sms_message_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_recurring ON transactions(recurring_payment_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_external_ref ON transactions(external_reference);',
    'CREATE INDEX IF NOT EXISTS idx_tx_dest_account ON transactions(destination_account_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_dest_acc_date ON transactions(destination_account_id, deleted_at, date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tx_type_date_active ON transactions(type, date) WHERE deleted_at IS NULL;',
    'CREATE INDEX IF NOT EXISTS idx_sms_status ON sms_review_queue(status, date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_sms_message_id ON sms_review_queue(sms_message_id);',
    'CREATE INDEX IF NOT EXISTS idx_sms_ref_direction ON sms_review_queue(reference_id, direction);',
    'CREATE INDEX IF NOT EXISTS idx_sms_amount ON sms_review_queue(amount);',
    'CREATE INDEX IF NOT EXISTS idx_receipts_tx ON receipts(transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_splits_tx ON transaction_splits(transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_splits_tx_cat ON transaction_splits(transaction_id, category_id, amount);',
    'CREATE INDEX IF NOT EXISTS idx_tx_splits_category ON transaction_splits(category_id, transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_tx_tags_tag ON transaction_tags(tag_id, transaction_id);',
    'CREATE INDEX IF NOT EXISTS idx_balance_adj_account ON balance_adjustments(account_id);',
    'CREATE INDEX IF NOT EXISTS idx_budgets_category ON budgets(category_id);',
    'CREATE INDEX IF NOT EXISTS idx_recurring_category ON recurring_payments(category_id);',
    'CREATE INDEX IF NOT EXISTS idx_recurring_account ON recurring_payments(account_id);',
    'CREATE INDEX IF NOT EXISTS idx_khata_entries_split ON khata_entries(split_id);',
    createPrimaryAccountIndex,
    ...createAppLogIndexes,
    ...createKhataIndexes,
    ...createExpenseGroupAndSplitIndexes,
  ];

  // ── Tiffin tracker (v9). Not part of [createIndexes]: the v7 and v8 steps
  // run that list on databases that have no tiffin tables yet. ──────────────

  static const String createTiffinProvidersTable = '''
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
    )
  ''';

  static const String createTiffinPeriodsTable = '''
    CREATE TABLE IF NOT EXISTS tiffin_periods (
      id TEXT PRIMARY KEY,
      provider_id TEXT NOT NULL,
      start_date TEXT NOT NULL,
      end_date TEXT NOT NULL,
      allocation INTEGER NOT NULL CHECK (allocation BETWEEN 0 AND 9999),
      policy_type TEXT NOT NULL,
      policy_value INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      CHECK (end_date >= start_date),
      FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
    )
  ''';

  static const String createTiffinScheduleVersionsTable = '''
    CREATE TABLE IF NOT EXISTS tiffin_schedule_versions (
      id TEXT PRIMARY KEY,
      provider_id TEXT NOT NULL,
      effective_from TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      UNIQUE (provider_id, effective_from),
      FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
    )
  ''';

  static const String createTiffinMealSlotsTable = '''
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
    )
  ''';

  static const String createTiffinMealEntriesTable = '''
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
      status_changed_at INTEGER NOT NULL,
      revision INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      CHECK (actual_minutes IS NULL OR status = 'taken'),
      UNIQUE (provider_id, entry_date, slot_key),
      FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE,
      FOREIGN KEY (period_id) REFERENCES tiffin_periods(id) ON DELETE RESTRICT
    )
  ''';

  static const String createTiffinCreditLedgerTable = '''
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
    )
  ''';

  static const String createTiffinBulkOperationsTable = '''
    CREATE TABLE IF NOT EXISTS tiffin_bulk_operations (
      id TEXT PRIMARY KEY,
      provider_id TEXT NOT NULL,
      start_date TEXT NOT NULL,
      end_date TEXT NOT NULL,
      scope_type TEXT NOT NULL CHECK (scope_type IN ('all','slots')),
      scope_slot_keys TEXT,
      reason TEXT CHECK (reason IS NULL OR length(reason) <= 200),
      affected_count INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      undone_at INTEGER,
      CHECK (end_date >= start_date),
      FOREIGN KEY (provider_id) REFERENCES tiffin_providers(id) ON DELETE CASCADE
    )
  ''';

  static const String createTiffinBulkChangesTable = '''
    CREATE TABLE IF NOT EXISTS tiffin_bulk_changes (
      bulk_id TEXT NOT NULL,
      entry_id TEXT NOT NULL,
      period_id TEXT NOT NULL,
      existed_before INTEGER NOT NULL,
      prev_status TEXT,
      prev_actual_minutes INTEGER,
      prev_remembered_minutes INTEGER,
      prev_reason TEXT,
      revision_after INTEGER NOT NULL,
      PRIMARY KEY (bulk_id, entry_id),
      FOREIGN KEY (bulk_id) REFERENCES tiffin_bulk_operations(id) ON DELETE CASCADE,
      FOREIGN KEY (entry_id) REFERENCES tiffin_meal_entries(id) ON DELETE CASCADE,
      FOREIGN KEY (period_id) REFERENCES tiffin_periods(id) ON DELETE CASCADE
    )
  ''';

  /// Parents before children.
  static const List<String> createTiffinTables = [
    createTiffinProvidersTable,
    createTiffinPeriodsTable,
    createTiffinScheduleVersionsTable,
    createTiffinMealSlotsTable,
    createTiffinMealEntriesTable,
    createTiffinCreditLedgerTable,
    createTiffinBulkOperationsTable,
    createTiffinBulkChangesTable,
  ];

  static const List<String> createTiffinIndexes = [
    'CREATE INDEX IF NOT EXISTS idx_tiffin_entries_date ON tiffin_meal_entries(entry_date DESC, id DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_entries_status ON tiffin_meal_entries(status, entry_date DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_entries_period ON tiffin_meal_entries(period_id);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_ledger_period ON tiffin_credit_ledger(period_id, entry_type);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_ledger_entry ON tiffin_credit_ledger(entry_id);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_periods_dates ON tiffin_periods(provider_id, start_date, end_date);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_versions_eff ON tiffin_schedule_versions(provider_id, effective_from DESC);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_bulk_changes_entry ON tiffin_bulk_changes(entry_id);',
    'CREATE INDEX IF NOT EXISTS idx_tiffin_bulk_ops_created ON tiffin_bulk_operations(created_at DESC);',
  ];
}
