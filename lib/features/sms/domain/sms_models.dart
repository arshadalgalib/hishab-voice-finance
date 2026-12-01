/// Domain models for the SMS import feature.
///
/// Kept independent of Drift so the parser and its tests never touch a
/// database. Persistence is handled by `SmsRepository` over the
/// `sms_import_records` table.
library;

import 'package:meta/meta.dart';

import '../../../domain/enums.dart';

/// One SMS message as delivered by the platform receiver.
@immutable
class SmsMessage {
  const SmsMessage({
    required this.platformId,
    required this.address,
    required this.body,
    required this.receivedAt,
  });

  /// Platform-assigned message id, or an empty string when unavailable.
  final String platformId;

  /// Sender address (phone number or shortcode), e.g. `+88017xxxxxxxx` or
  /// `BKASH`.
  final String? address;

  /// Full message body exactly as received.
  final String body;

  /// When the device received the SMS.
  final DateTime receivedAt;

  @override
  String toString() =>
      'SmsMessage(platformId: $platformId, address: $address, receivedAt: $receivedAt)';
}

/// The result of parsing one SMS message into a ledger candidate.
@immutable
class SmsParseResult {
  const SmsParseResult._({
    required this.status,
    this.candidate,
    this.reason,
  });

  /// A parseable candidate was produced.
  factory SmsParseResult.parsed(SmsImportCandidate candidate) =>
      SmsParseResult._(status: SmsParseStatus.parsed, candidate: candidate);

  /// The message was intentionally skipped (e.g. not a financial SMS).
  factory SmsParseResult.skipped(String reason) =>
      SmsParseResult._(status: SmsParseStatus.skipped, reason: reason);

  /// The message looked financial but could not be parsed reliably.
  factory SmsParseResult.failed(String reason) =>
      SmsParseResult._(status: SmsParseStatus.failed, reason: reason);

  final SmsParseStatus status;
  final SmsImportCandidate? candidate;
  final String? reason;

  bool get isParsed => status == SmsParseStatus.parsed;
}

/// Whether a message could be turned into a candidate.
enum SmsParseStatus {
  parsed,
  skipped,
  failed,
}

/// A candidate transaction extracted from an SMS. The caller (the import
/// service) resolves the wallet and category against the user's real data
/// before creating a ledger row.
@immutable
class SmsImportCandidate {
  const SmsImportCandidate({
    required this.amountPoisha,
    required this.type,
    required this.walletId,
    this.categoryId,
    required this.description,
    this.merchant,
    this.counterparty,
    this.occurredAt,
    this.confidence = 0.0,
  });

  /// Amount in poisha, always positive.
  final int amountPoisha;

  /// Transaction direction decided by the classifier.
  final TransactionType type;

  /// Wallet id the parser matched (may be ambiguous — the service decides).
  final String walletId;

  /// Category id the parser matched, if any.
  final String? categoryId;

  /// Human-readable description, e.g. the merchant or purpose.
  final String description;

  final String? merchant;
  final String? counterparty;

  /// When the money moved, defaults to the SMS received time.
  final DateTime? occurredAt;

  /// Confidence in the parse (0..1). The UI may require confirmation below a
  /// threshold.
  final double confidence;

  DateTime get effectiveOccurredAt => occurredAt ?? DateTime.now();
}

/// How a pending import should be resolved by the user.
enum SmsImportResolution {
  /// Create the ledger transaction as parsed.
  accept,
  /// Edit the parsed fields before creating.
  edit,
  /// Skip this message; do not import.
  skip,
}