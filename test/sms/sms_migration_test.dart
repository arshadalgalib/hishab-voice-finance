import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';

import 'package:personal_finance_manager/data/local/app_database.dart';

/// v1 schema: the three tables `sms_import_records` references, at schema
/// version 1, plus one seed wallet so we can assert data survives the upgrade.
const String kV1Schema = '''
PRAGMA foreign_keys = OFF;
CREATE TABLE wallets (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  type TEXT NOT NULL,
  opening_balance_poisha INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE categories (
  id TEXT NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE transactions (
  id TEXT NOT NULL PRIMARY KEY,
  type TEXT NOT NULL,
  amount_poisha INTEGER NOT NULL,
  wallet_id TEXT NOT NULL REFERENCES wallets (id) ON DELETE RESTRICT,
  occurred_at TEXT NOT NULL,
  day_key TEXT NOT NULL,
  source TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
INSERT INTO wallets VALUES ('w-1', 'Cash', 'cash', 0, '2026-03-11 10:00:00', '2026-03-11 10:00:00');
PRAGMA user_version = 1;
''';

void main() {
  test('migrating a v1 database to v2 creates sms_import_records', () async {
    final database = NativeDatabase.memory(setup: (db) {
      for (final statement in kV1Schema.split(';')) {
        final trimmed = statement.trim();
        if (trimmed.isNotEmpty) db.execute(trimmed);
      }
    });

    final appDb = AppDatabase(database);
    try {
      expect(appDb.schemaVersion, 2);

      // sms_import_records now exists.
      final tables = await appDb.customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'sms_import_records'",
      ).get();
      expect(tables.isNotEmpty, isTrue);

      // The fingerprint column carries a UNIQUE constraint (deduplication).
      final sqlRows = await appDb.customSelect(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'sms_import_records'",
      ).get();
      final createSql = sqlRows.first.read<String>('sql');
      expect(createSql, contains('UNIQUE'));
      expect(createSql, contains('fingerprint'));

      // v1 data survived the upgrade.
      final wallets = await appDb.customSelect('SELECT id FROM wallets').get();
      expect(wallets.map((r) => r.read<String>('id')), contains('w-1'));
    } finally {
      await appDb.close();
    }
  });
}
