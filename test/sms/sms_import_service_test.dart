import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_manager/core/utils/id_generator.dart';
import 'package:personal_finance_manager/domain/enums.dart';
import 'package:personal_finance_manager/features/sms/application/sms_import_service.dart';
import 'package:personal_finance_manager/features/sms/data/sms_repository.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_models.dart';
import 'package:personal_finance_manager/test/helpers/test_env.dart';

void main() {
  late TestEnv env;

  setUp(() {
    env = TestEnv.create();
  });

  tearDown(() {
    env.dispose();
  });

  Future<void> _seed() async {
    await env.wallets.createWallet(name: 'bKash', type: WalletType.bkash);
    await env.wallets.createWallet(name: 'Cash', type: WalletType.cash);
    await env.categories.create(
      name: 'Food & Dining',
      kind: CategoryKind.expense,
      keywords: <String>['বাজার', 'খাবার', 'lunch'],
    );
  }

  SmsImportService _service() => SmsImportService(
    db: env.db,
    smsRepository: SmsRepository(db: env.db),
    transactionService: env.transactionService,
    wallets: env.wallets,
    categories: env.categories,
    ids: const UuidGenerator(),
    clock: env.clock,
    settings: env.settings,
  );

  SmsMessage _sms(String body) => SmsMessage(
    platformId: 'plat-1',
    address: '+8801700000000',
    body: body,
    receivedAt: DateTime(2026, 3, 11, 10, 30),
  );

  test('imports an expense SMS when auto-import is on', () async {
    await _seed();
    await env.settings.update(
      (current) => current.copyWith(smsImportEnabled: true),
    );

    final result = await _service().importMessage(
      _sms('বিকাশ থেকে ২৫০ টাকা বাজার করেছি'),
    );

    expect(result.outcome, SmsImportOutcome.imported);
    expect(result.transactionId, isNotNull);

    final tx = await env.transactions.find(result.transactionId!);
    expect(tx, isNotNull);
    expect(tx!.amountPoisha, 25000);
    expect(tx.type, TransactionType.expense);
    expect(tx.source, TransactionSource.import_);

    final record = await (env.db.select(env.db.smsImportRecords)
          ..where((t) => t.id.equals(result.recordId)))
        .getSingle();
    expect(record.status, SmsImportStatus.processed);
    expect(record.transactionId, result.transactionId);
  });

  test('leaves an SMS pending for review when auto-import is off', () async {
    await _seed();

    final result = await _service().importMessage(
      _sms('বিকাশ থেকে ২৫০ টাকা বাজার করেছি'),
    );

    expect(result.outcome, SmsImportOutcome.pendingReview);
    expect(result.transactionId, isNull);

    final record = await (env.db.select(env.db.smsImportRecords)
          ..where((t) => t.id.equals(result.recordId)))
        .getSingle();
    expect(record.status, SmsImportStatus.pending);
  });

  test('does not re-import a message with the same fingerprint', () async {
    await _seed();
    await env.settings.update(
      (current) => current.copyWith(smsImportEnabled: true),
    );

    final sms = _sms('বিকাশ থেকে ২৫০ টাকা বাজার করেছি');
    final first = await _service().importMessage(sms);
    expect(first.outcome, SmsImportOutcome.imported);

    final second = await _service().importMessage(sms);
    expect(second.outcome, SmsImportOutcome.duplicate);
  });

  test('skips a non-financial SMS', () async {
    await _seed();
    await env.settings.update(
      (current) => current.copyWith(smsImportEnabled: true),
    );

    final result = await _service().importMessage(_sms('Welcome to Hishab'));

    expect(result.outcome, SmsImportOutcome.skipped);
    expect(result.transactionId, isNull);
  });
}
