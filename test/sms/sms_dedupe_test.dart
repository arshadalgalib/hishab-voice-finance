import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_manager/data/local/app_database.dart';
import 'package:personal_finance_manager/domain/models/aggregates.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_dedupe.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_models.dart';

void main() {
  group('fingerprintOf', () {
    test('is stable across re-delivery within the same minute', () {
      final a = fingerprintOf(
        address: '+8801700000000',
        body: 'বিকাশ থেকে ২৫০ টাকা বাজার করেছি',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 30, 5),
      );
      final b = fingerprintOf(
        address: '+8801700000000',
        body: 'বিকাশ থেকে ২৫০ টাকা বাজার করেছি',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 30, 55),
      );
      expect(a, b);
    });

    test('changes when the minute rolls over', () {
      final a = fingerprintOf(
        address: '+8801700000000',
        body: 'hello',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 30),
      );
      final b = fingerprintOf(
        address: '+8801700000000',
        body: 'hello',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 31),
      );
      expect(a, isNot(b));
    });

    test('differs when the sender differs', () {
      final a = fingerprintOf(
        address: '+8801700000000',
        body: 'hello',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 30),
      );
      final b = fingerprintOf(
        address: '+8801700000001',
        body: 'hello',
        amountPoisha: 25000,
        receivedAt: DateTime(2026, 3, 11, 10, 30),
      );
      expect(a, isNot(b));
    });
  });

  group('isDuplicateFingerprint', () {
    final now = DateTime(2026, 3, 11, 10, 30);
    final records = <SmsImportRecordRow>[
      SmsImportRecordRow(
        id: 'r-1',
        body: 'first',
        receivedAt: now,
        dayKey: '2026-03-11',
        fingerprint: 'fp-a',
        createdAt: now,
        status: SmsImportStatus.pending,
      ),
    ];

    test('matches an existing record', () {
      final fp = SmsFingerprint('fp-a');
      expect(isDuplicateFingerprint(fp, records), isTrue);
    });

    test('does not match a different fingerprint', () {
      final fp = SmsFingerprint('fp-b');
      expect(isDuplicateFingerprint(fp, records), isFalse);
    });
  });

  group('isProbableTransactionDuplicate', () {
    final occurred = DateTime(2026, 3, 11, 10, 30);
    final candidate = SmsImportCandidate(
      amountPoisha: 25000,
      type: TransactionType.expense,
      walletId: 'w-bkash',
      description: 'bazar',
      occurredAt: occurred,
    );

    final recent = <TransactionListItem>[
      TransactionListItem(
        id: 'tx-1',
        type: TransactionType.expense,
        amountPoisha: 25000,
        occurredAt: occurred,
        walletId: 'w-bkash',
        walletName: 'bKash',
        source: TransactionSource.manual,
      ),
    ];

    test('detects a same-amount same-wallet duplicate within the window', () {
      expect(isProbableTransactionDuplicate(candidate: candidate, recent: recent), isTrue);
    });

    test('ignores a different wallet', () {
      final other = candidate.copyWith(walletId: 'w-cash');
      expect(isProbableTransactionDuplicate(candidate: other, recent: recent), isFalse);
    });

    test('ignores a different amount', () {
      final other = candidate.copyWith(amountPoisha: 50000);
      expect(isProbableTransactionDuplicate(candidate: other, recent: recent), isFalse);
    });

    test('ignores a transaction outside the window', () {
      final stale = TransactionListItem(
        id: 'tx-stale',
        type: TransactionType.expense,
        amountPoisha: 25000,
        occurredAt: occurred.subtract(const Duration(minutes: 11)),
        walletId: 'w-bkash',
        walletName: 'bKash',
        source: TransactionSource.manual,
      );
      expect(isProbableTransactionDuplicate(candidate: candidate, recent: [stale]), isFalse);
    });
  });
}
