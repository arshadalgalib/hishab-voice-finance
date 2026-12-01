/// Repository over the `sms_import_records` table.
///
/// All reads/writes go through the drift database so imports share the same
/// connection pragmas and foreign keys as the rest of the ledger.
library;

import 'package:drift/drift.dart';

import '../../../data/local/app_database.dart' as local;
import '../../../domain/enums.dart';

class SmsRepository {
  SmsRepository({required local.AppDatabase db}) : _db = db;

  final local.AppDatabase _db;

  /// Inserts a new import record and returns its id.
  Future<String> insertRecord({
    required String id,
    String? address,
    required String body,
    required DateTime receivedAt,
    required String dayKey,
    required String fingerprint,
    required SmsImportStatus status,
    int? amountPoisha,
    TransactionType? parsedType,
    String? walletId,
    String? categoryId,
    String? transactionId,
    String? description,
    String? error,
  }) async {
    await _db.into(_db.smsImportRecords).insert(
      local.SmsImportRecordsCompanion.insert(
        id: id,
        address: Value(address),
        body: body,
        receivedAt: receivedAt,
        dayKey: dayKey,
        fingerprint: fingerprint,
        createdAt: DateTime.now(),
        status: status,
        amountPoisha: Value(amountPoisha),
        parsedType: Value(parsedType),
        walletId: Value(walletId),
        categoryId: Value(categoryId),
        transactionId: Value(transactionId),
        description: Value(description),
        error: Value(error),
      ),
    );
    return id;
  }

  /// Existing record with [fingerprint], if any (used for dedupe).
  Future<local.SmsImportRecordRow?> findByFingerprint(String fingerprint) =>
      (_db.select(_db.smsImportRecords)
            ..where((t) => t.fingerprint.equals(fingerprint))
            ..limit(1))
          .getSingleOrNull();

  /// All records with [status], newest first.
  Future<List<local.SmsImportRecordRow>> findByStatus(
    SmsImportStatus status, {
    int limit = 200,
  }) =>
      (_db.select(_db.smsImportRecords)
            ..where((t) => t.status.equalsValue(status))
            ..orderBy([(t) => OrderingTerm.desc(t.receivedAt)])
            ..limit(limit))
          .get();

  /// Pending records, newest first.
  Stream<List<local.SmsImportRecordRow>> watchPending() =>
      (_db.select(_db.smsImportRecords)
            ..where((t) => t.status.equalsValue(SmsImportStatus.pending))
            ..orderBy([(t) => OrderingTerm.desc(t.receivedAt)]))
          .watch();

  /// Records imported today, grouped for the dashboard banner count.
  Future<int> countPending() =>
      (_db.select(_db.smsImportRecords)
            ..where((t) => t.status.equalsValue(SmsImportStatus.pending)))
          .get().then((rows) => rows.length);

  /// Marks [id] as processed, optionally linking the created transaction and
  /// storing the parsed fields.
  Future<void> markProcessed({
    required String id,
    String? transactionId,
    int? amountPoisha,
    TransactionType? parsedType,
    String? walletId,
    String? categoryId,
    String? description,
  }) async {
    await (_db.update(_db.smsImportRecords)..where((t) => t.id.equals(id)))
        .write(
      local.SmsImportRecordsCompanion(
        status: Value(SmsImportStatus.processed),
        transactionId: Value(transactionId),
        amountPoisha: Value(amountPoisha),
        parsedType: Value(parsedType),
        walletId: Value(walletId),
        categoryId: Value(categoryId),
        description: Value(description),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Marks [id] as failed with [error].
  Future<void> markFailed(String id, String error) async {
    await (_db.update(_db.smsImportRecords)..where((t) => t.id.equals(id)))
        .write(
      local.SmsImportRecordsCompanion(
        status: Value(SmsImportStatus.failed),
        error: Value(error),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Marks [id] as skipped (intentionally not imported).
  Future<void> markSkipped(String id) async {
    await (_db.update(_db.smsImportRecords)..where((t) => t.id.equals(id)))
        .write(
      local.SmsImportRecordsCompanion(
        status: Value(SmsImportStatus.skipped),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Deletes records older than [olderThan] (retention).
  Future<void> pruneOlderThan(DateTime olderThan) => (_db.delete(
    _db.smsImportRecords,
  )..where((t) => t.createdAt.isBefore(olderThan))).go();
}
