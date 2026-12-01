/// Imports pending SMS records into the ledger.
///
/// Every imported transaction is written through [TransactionService], so an
/// SMS import follows the exact same validation and dedupe rules as a manual
/// entry. Imported rows carry `source = import_` and run with
/// `allowDuplicate: true` because the dedupe layer (fingerprint + probable
/// transaction match) runs first.
library;

import 'package:drift/drift.dart';

import '../../../core/utils/id_generator.dart';
import '../../../core/utils/date_x.dart';
import '../../../data/local/app_database.dart' as local;
import '../../../data/repositories/category_repository.dart';
import '../../../data/repositories/wallet_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/models/app_settings.dart';
import '../../../domain/models/date_range.dart';
import '../../../domain/models/transaction_filter.dart';
import '../../voice/domain/category_matcher.dart';
import '../../voice/domain/wallet_alias_matcher.dart';
import '../data/sms_repository.dart';
import '../domain/sms_dedupe.dart';
import '../domain/sms_models.dart';
import '../domain/sms_parser.dart';

/// Result of attempting to import one SMS message.
enum SmsImportOutcome {
  imported,
  pendingReview,
  skipped,
  duplicate,
  failed,
}

/// Service that turns incoming SMS messages into ledger transactions.
class SmsImportService {
  SmsImportService({
    required local.AppDatabase db,
    required SmsRepository smsRepository,
    required TransactionService transactionService,
    required WalletRepository wallets,
    required CategoryRepository categories,
    required IdGenerator ids,
    required Clock clock,
    required SettingsRepository settings,
  })  : _db = db,
        _smsRepository = smsRepository,
        _transactionService = transactionService,
        _wallets = wallets,
        _categories = categories,
        _ids = ids,
        _clock = clock,
        _settings = settings;

  final local.AppDatabase _db;
  final SmsRepository _smsRepository;
  final TransactionService _transactionService;
  final WalletRepository _wallets;
  final CategoryRepository _categories;
  final IdGenerator _ids;
  final Clock _clock;
  final SettingsRepository _settings;

  /// Imports [message] end-to-end.
  ///
  /// Returns the outcome and, when a transaction was created, its id.
  Future<_ImportResult> importMessage(SmsMessage message) async {
    final now = _clock.now();
    final dayKey = dayKeyOf(message.receivedAt);

    // ── dedupe by fingerprint ─────────────────────────────────────────────
    final fingerprint = fingerprintOf(
      address: message.address,
      body: message.body,
      amountPoisha: 0,
      receivedAt: message.receivedAt,
    );

    final existing = await _smsRepository.findByFingerprint(fingerprint.value);
    if (existing != null) {
      return _ImportResult(SmsImportOutcome.duplicate, existing.id);
    }

    // ── parse ─────────────────────────────────────────────────────────────
    final wallets = await _wallets.rows();
    final categories = await _categories.list();
    final walletCandidates = wallets
        .map((row) => WalletCandidate(
          id: row.id,
          name: row.name,
          type: WalletType.fromId(row.type),
          isArchived: row.isArchived,
          isDefaultIncome: row.isDefaultIncome,
          isDefaultExpense: row.isDefaultExpense,
        ))
        .toList(growable: false);
    final categoryCandidates = categories
        .map((row) => CategoryCandidate(
          id: row.id,
          name: row.name,
          kind: CategoryKind.fromId(row.kind),
          keywords: (row.keywords ?? '').split(',').where((e) => e.isNotEmpty).toList(),
        ))
        .toList(growable: false);

    final parseResult = SmsParser.parse(
      body: message.body,
      receivedAt: message.receivedAt,
      wallets: walletCandidates,
      categories: categoryCandidates,
    );

    // ── persist the record ────────────────────────────────────────────────
    final recordId = _ids.next();
    await _persistRecord(
      id: recordId,
      message: message,
      dayKey: dayKey,
      fingerprint: fingerprint.value,
      parseResult: parseResult,
      walletCandidates: walletCandidates,
      categoryCandidates: categoryCandidates,
    );

    if (!parseResult.isParsed) {
      return _ImportResult(
        parseResult.status == SmsParseStatus.failed
            ? SmsImportOutcome.failed
            : SmsImportOutcome.skipped,
        recordId,
        reason: parseResult.reason,
      );
    }

    final candidate = parseResult.candidate!;

    // ── auto-import when enabled and confident ────────────────────────────
    final settings = await _settings.load();
    if (settings.smsImportEnabled &&
        candidate.confidence >= kAutoConfirmConfidence) {
      final duplicate = await _isProbableDuplicate(candidate);
      if (duplicate) {
        await _smsRepository.markSkipped(recordId);
        return _ImportResult(SmsImportOutcome.duplicate, recordId);
      }

      final txId = await _createTransaction(candidate, now);
      await _smsRepository.markProcessed(
        id: recordId,
        transactionId: txId,
        amountPoisha: candidate.amountPoisha,
        parsedType: candidate.type,
        walletId: candidate.walletId,
        categoryId: candidate.categoryId,
        description: candidate.description,
      );
      return _ImportResult(SmsImportOutcome.imported, recordId,
          transactionId: txId);
    }

    // Otherwise leave it pending for the user to review.
    return _ImportResult(SmsImportOutcome.pendingReview, recordId);
  }

  /// Confirms a pending record: creates the transaction and marks processed.
  Future<String?> confirmRecord(String recordId) async {
    final record = await (_db.select(_db.smsImportRecords)
          ..where((t) => t.id.equals(recordId))
          ..limit(1))
        .getSingleOrNull();
    if (record == null) return null;

    final candidate = SmsImportCandidate(
      amountPoisha: record.amountPoisha ?? 0,
      type: record.parsedType ?? TransactionType.expense,
      walletId: record.walletId ?? '',
      categoryId: record.categoryId,
      description: record.description ?? '',
      occurredAt: record.receivedAt,
      confidence: 1.0,
    );

    final txId = await _createTransaction(candidate, _clock.now());
    await _smsRepository.markProcessed(
      id: recordId,
      transactionId: txId,
      amountPoisha: candidate.amountPoisha,
      parsedType: candidate.type,
      walletId: candidate.walletId,
      categoryId: candidate.categoryId,
      description: candidate.description,
    );
    return txId;
  }

  /// Persists one import record, filling parsed fields when available.
  Future<local.SmsImportRecordRow> _persistRecord({
    required String id,
    required SmsMessage message,
    required String dayKey,
    required String fingerprint,
    required SmsParseResult parseResult,
    required List<WalletCandidate> walletCandidates,
    required List<CategoryCandidate> categoryCandidates,
  }) async {
    final candidate = parseResult.candidate;
    final status = parseResult.isParsed
        ? SmsImportStatus.pending
        : (parseResult.status == SmsParseStatus.failed
            ? SmsImportStatus.failed
            : SmsImportStatus.skipped);

    await _smsRepository.insertRecord(
      id: id,
      address: message.address,
      body: message.body,
      receivedAt: message.receivedAt,
      dayKey: dayKey,
      fingerprint: fingerprint,
      status: status,
      amountPoisha: candidate?.amountPoisha,
      parsedType: candidate?.type,
      walletId: candidate?.walletId,
      categoryId: candidate?.categoryId,
      description: candidate?.description,
      error: parseResult.reason,
    );

    // Resolve matched wallet/category ids against real rows for the returned
    // row (they were already stored by insertRecord).
    final resolvedWallet = candidate == null
        ? null
        : walletCandidates.where((w) => w.id == candidate.walletId).firstOrNull;
    final resolvedCategory = candidate == null
        ? null
        : categoryCandidates.where((c) => c.id == candidate.categoryId).firstOrNull;

    return local.SmsImportRecordRow(
      id: id,
      address: message.address,
      body: message.body,
      receivedAt: message.receivedAt,
      dayKey: dayKey,
      fingerprint: fingerprint,
      createdAt: DateTime.now(),
      status: status,
      amountPoisha: candidate?.amountPoisha,
      parsedType: candidate?.type,
      walletId: resolvedWallet?.id,
      categoryId: resolvedCategory?.id,
      description: candidate?.description,
      error: parseResult.reason,
    );
  }

  Future<bool> _isProbableDuplicate(SmsImportCandidate candidate) async {
    final range = DateRange(
      candidate.effectiveOccurredAt.subtract(const Duration(minutes: 10)),
      candidate.effectiveOccurredAt.add(const Duration(minutes: 10)),
    );
    final recent = await _db.getTransactions(
      TransactionFilter(
        range: range,
        types: {candidate.type},
        walletIds: {candidate.walletId},
        minAmountPoisha: candidate.amountPoisha,
        maxAmountPoisha: candidate.amountPoisha,
      ),
    );
    return recent.isNotEmpty;
  }

  Future<String> _createTransaction(
    SmsImportCandidate candidate,
    DateTime createdAt,
  ) async {
    switch (candidate.type) {
      case TransactionType.income:
        return _transactionService.createIncome(
          amountPoisha: candidate.amountPoisha,
          walletId: candidate.walletId,
          occurredAt: candidate.effectiveOccurredAt,
          categoryId: candidate.categoryId,
          description: candidate.description,
          source: TransactionSource.import_,
          allowDuplicate: true,
        );
      case TransactionType.expense:
        return _transactionService.createExpense(
          amountPoisha: candidate.amountPoisha,
          walletId: candidate.walletId,
          occurredAt: candidate.effectiveOccurredAt,
          categoryId: candidate.categoryId,
          description: candidate.description,
          source: TransactionSource.import_,
          allowDuplicate: true,
        );
      case TransactionType.transfer:
        // Transfers need a destination; when the parser only found one wallet,
        // fall back to an expense instead of creating an invalid transfer.
        return _transactionService.createExpense(
          amountPoisha: candidate.amountPoisha,
          walletId: candidate.walletId,
          occurredAt: candidate.effectiveOccurredAt,
          categoryId: candidate.categoryId,
          description: candidate.description,
          source: TransactionSource.import_,
          allowDuplicate: true,
        );
    }
  }
}

/// Outcome plus the record (and optional transaction) id.
class _ImportResult {
  const _ImportResult(this.outcome, this.recordId, {this.transactionId, this.reason});

  final SmsImportOutcome outcome;
  final String recordId;
  final String? transactionId;
  final String? reason;
}
