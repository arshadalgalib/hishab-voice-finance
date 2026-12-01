/// Deduplication for imported SMS messages.
///
/// An incoming SMS is considered a duplicate when its *fingerprint* — a sha256
/// of sender + normalised body + amount + received minute — matches a record
/// already in `sms_import_records`, or when a ledger transaction with the same
/// amount and wallet was created within the duplicate window.
library;

import 'dart:convert';
import 'crypto';

import '../../../data/local/app_database.dart';
import '../../../domain/models/aggregates.dart';
import '../../voice/domain/text_normalizer.dart';

/// Fingerprint for one SMS message, used to detect re-delivery of the same
/// message by the platform.
class SmsFingerprint {
  const SmsFingerprint(this.value);
  final String value;

  @override
  String toString() => 'SmsFingerprint($value)';
}

/// Computes the dedupe fingerprint for [message].
///
/// The fingerprint is stable across re-delivery of the same SMS: the body is
/// normalised (punctuation stripped, Bengali digits converted), the amount is
/// extracted and the received time is rounded down to the minute so a message
/// redelivered seconds later still matches.
SmsFingerprint fingerprintOf({
  required String? address,
  required String body,
  required int amountPoisha,
  required DateTime receivedAt,
}) {
  final normalized = TextNormalizer.normalize(body).normalized;
  final minute = DateTime(
    receivedAt.year,
    receivedAt.month,
    receivedAt.day,
    receivedAt.hour,
    receivedAt.minute,
  );
  final source =
      '${address ?? ''}|$normalized|$amountPoisha|${minute.toIso8601String()}';
  final digest = sha256.convert(utf8.encode(source));
  return SmsFingerprint(base64Url.encode(digest.bytes));
}

/// Whether [fingerprint] matches any existing import record.
bool isDuplicateFingerprint(
  SmsFingerprint fingerprint,
  Iterable<SmsImportRecordRow> existing,
) =>
    existing.any((r) => r.fingerprint == fingerprint.value);

/// Whether a ledger transaction is a probable duplicate of [candidate].
///
/// Mirrors [TransactionService.create]'s duplicate rule: same type, amount and
/// wallet within [window] (default 10 minutes).
bool isProbableTransactionDuplicate({
  required SmsImportCandidate candidate,
  required Iterable<TransactionListItem> recent,
  Duration window = const Duration(minutes: 10),
}) {
  final start = candidate.effectiveOccurredAt.subtract(window);
  final end = candidate.effectiveOccurredAt.add(window);
  return recent.any((tx) {
    if (tx.type != candidate.type) return false;
    if (tx.amountPoisha != candidate.amountPoisha) return false;
    if (tx.walletId != candidate.walletId) return false;
    final occurred = tx.occurredAt;
    return !occurred.isBefore(start) && !occurred.isAfter(end);
  });
}
