import 'package:flutter_test/flutter_test.dart';
import 'package:personal_finance_manager/domain/enums.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_models.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_parser.dart';
import 'package:personal_finance_manager/features/voice/domain/category_matcher.dart';
import 'package:personal_finance_manager/features/voice/domain/wallet_alias_matcher.dart';

const List<WalletCandidate> _wallets = <WalletCandidate>[
  WalletCandidate(id: 'w-cash', name: 'Cash', type: WalletType.cash),
  WalletCandidate(id: 'w-bkash', name: 'bKash', type: WalletType.bkash),
  WalletCandidate(id: 'w-nagad', name: 'Nagad', type: WalletType.nagad),
  WalletCandidate(id: 'w-rocket', name: 'Rocket', type: WalletType.rocket),
  WalletCandidate(id: 'w-bank', name: 'City Bank', type: WalletType.bank),
  WalletCandidate(id: 'w-savings', name: 'Savings', type: WalletType.savings),
];

const List<CategoryCandidate> _categories = <CategoryCandidate>[
  CategoryCandidate(
    id: 'c-food',
    name: 'Food & Dining',
    kind: CategoryKind.expense,
    keywords: <String>['খাবার', 'বাজার', 'লাঞ্চ', 'lunch', 'restaurant'],
  ),
  CategoryCandidate(
    id: 'c-transport',
    name: 'Transport',
    kind: CategoryKind.expense,
    keywords: <String>['রিকশা', 'বাস', 'সিএনজি', 'bus', 'rickshaw'],
  ),
  CategoryCandidate(
    id: 'c-salary',
    name: 'Salary',
    kind: CategoryKind.income,
    keywords: <String>['বেতন', 'salary', 'মাইনে'],
  ),
];

SmsParseResult _parse(String body) => SmsParser.parse(
  body: body,
  receivedAt: DateTime(2026, 3, 11, 10, 30),
  wallets: _wallets,
  categories: _categories,
);

void main() {
  group('Bengali expense SMS', () {
    final result = _parse('বিকাশ থেকে ২৫০ টাকা বাজার করেছি');

    test('is parsed as an expense', () {
      expect(result.isParsed, isTrue);
      expect(result.candidate?.type, TransactionType.expense);
    });

    test('reads the amount', () {
      expect(result.candidate?.amountPoisha, 25000);
    });

    test('resolves the bkash wallet', () {
      expect(result.candidate?.walletId, 'w-bkash');
    });

    test('matches the food category', () {
      expect(result.candidate?.categoryId, 'c-food');
    });
  });

  group('English income SMS', () {
    final result = _parse('Salary 30000 taka credited to City Bank');

    test('is parsed as income', () {
      expect(result.isParsed, isTrue);
      expect(result.candidate?.type, TransactionType.income);
    });

    test('reads the amount', () {
      expect(result.candidate?.amountPoisha, 3000000);
    });

    test('uses the bank wallet', () {
      expect(result.candidate?.walletId, 'w-bank');
    });

    test('matches the salary category', () {
      expect(result.candidate?.categoryId, 'c-salary');
    });
  });

  group('mobile money recharge', () {
    final result = _parse('বিকাশে ১১০ টাকা রিচার্জ করা হয়েছে');

    test('is parsed as an expense', () {
      expect(result.isParsed, isTrue);
      expect(result.candidate?.type, TransactionType.expense);
    });

    test('reads 110 taka', () {
      expect(result.candidate?.amountPoisha, 11000);
    });
  });

  group('non-financial SMS is skipped', () {
    test('welcome message without an amount', () {
      final result = _parse('Welcome to Hishab Voice Finance');
      expect(result.status, SmsParseStatus.skipped);
      expect(result.candidate, isNull);
    });

    test('OTP without a wallet or currency signal', () {
      final result = _parse('Your verification code is 123456');
      // Contains a number so it passes the financial screen, but no
      // directional signal → fails rather than being guessed.
      expect(result.status, SmsParseStatus.failed);
    });
  });

  group('amount but no direction fails', () {
    test('a bare amount is not guessed', () {
      final result = _parse('৫০০ টাকা');
      expect(result.status, SmsParseStatus.failed);
      expect(result.candidate, isNull);
    });
  });
}
