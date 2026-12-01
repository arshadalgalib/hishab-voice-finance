/// Parses a raw SMS message into an [SmsImportCandidate].
///
/// The parser is *pure*: it receives the user's wallets and categories as
/// candidates and never touches a database. The caller resolves matches and
/// persists the result. All amount parsing reuses the voice pipeline so a
/// Bangladeshi SMS is read the same way a voice transcript would be.
///
/// ## What counts as a financial SMS
/// A message is treated as financial when it contains an amount *and* at least
/// one directional signal (a currency word, a wallet name or a category
/// keyword). Pure OTP or promotional messages are skipped.
library;

import '../../voice/domain/bengali_number_parser.dart';
import '../../voice/domain/category_matcher.dart';
import '../../voice/domain/text_normalizer.dart';
import '../../voice/domain/transaction_type_classifier.dart';
import '../../voice/domain/wallet_alias_matcher.dart';
import 'sms_models.dart';

/// Currency words that strongly suggest a financial message.
const Set<String> _currencyWords = <String>{
  'টাকা',
  'টাকার',
  'টাকায়',
  'tk',
  'taka',
  'bdt',
  '৳',
};

/// Threshold below which the confirmation screen asks the user to review.
const double kAutoConfirmConfidence = 0.7;

/// Parses one SMS body into a candidate, or explains why it could not be
/// parsed.
class SmsParser {
  const SmsParser._();

  /// Parses [body] received at [receivedAt] against the user's [wallets] and
  /// [categories].
  ///
  /// Returns [SmsParseResult.skipped] when the message is not financial, and
  /// [SmsParseResult.failed] when it looks financial but no amount could be
  /// read or the direction could not be determined.
  static SmsParseResult parse({
    required String body,
    required DateTime receivedAt,
    required List<WalletCandidate> wallets,
    required List<CategoryCandidate> categories,
  }) {
    final normalized = TextNormalizer.normalize(body);

    // Quick bail-out: not enough signal to be a financial message.
    if (!_looksFinancial(normalized)) {
      return SmsParseResult.skipped('Not a financial message');
    }

    // ── amount ─────────────────────────────────────────────────────────────
    final amountMatch = BengaliNumberParser.findAmount(normalized.tokens);
    if (amountMatch == null) {
      return SmsParseResult.failed('No amount found');
    }
    final amountPoisha = (amountMatch.taka * 100).round();
    if (amountPoisha <= 0) {
      return SmsParseResult.failed('Non-positive amount');
    }

    // ── wallet mentions ────────────────────────────────────────────────────
    final walletMatcher = WalletAliasMatcher(wallets);
    final walletMatches = walletMatcher.findAll(normalized);
    final resolvedWallet = _resolveWallet(walletMatches, wallets);

    // ── classify direction ─────────────────────────────────────────────────
    final categoryMatcher = CategoryMatcher(categories);

    // Tentative classification without category evidence.
    var classification = TransactionTypeClassifier.classify(
      tokens: normalized.tokens,
      walletMatches: walletMatches,
      extraExpenseWords: _currencyWords,
    );

    // Match categories for the (tentative) direction, then re-classify with
    // the category as evidence.
    CategoryMatch? categoryMatch;
    if (classification.type != null) {
      final kind = classification.type!.isIncome
          ? CategoryKind.income
          : CategoryKind.expense;
      categoryMatch = categoryMatcher.findBest(normalized, kind: kind);
      if (categoryMatch != null) {
        classification = TransactionTypeClassifier.classify(
          tokens: normalized.tokens,
          walletMatches: walletMatches,
          categoryMatch: categoryMatch,
          extraExpenseWords: _currencyWords,
        );
      }
    }

    var type = classification.type;
    if (type == null) {
      return SmsParseResult.failed('Direction unclear');
    }

    // A transfer needs two distinct resolved wallets; otherwise fall back to
    // an expense out of the single wallet so the stored type matches what is
    // actually written.
    if (type == TransactionType.transfer) {
      final resolved = walletMatches.where((m) => m.isResolved).toList();
      if (resolved.length < 2) {
        type = TransactionType.expense;
      }
    }

    final walletId = resolvedWallet?.id;
    if (walletId == null) {
      return SmsParseResult.failed('No wallet identified');
    }

    // ── description / merchant ────────────────────────────────────────────
    final description = _extractDescription(normalized, amountMatch);

    var confidence = classification.margin / 5.0;
    if (categoryMatch != null) confidence += 0.1;
    confidence = confidence.clamp(0.0, 1.0);

    return SmsParseResult.parsed(
      SmsImportCandidate(
        amountPoisha: amountPoisha,
        type: type,
        walletId: walletId,
        categoryId: categoryMatch?.categoryId,
        description: description,
        occurredAt: receivedAt,
        confidence: confidence,
      ),
    );
  }

  /// True when [text] looks like a financial message worth parsing.
  static bool _looksFinancial(NormalizedText text) {
    final tokens = text.tokens;
    if (tokens.isEmpty) return false;
    // Must mention money in some form.
    var moneySignal = false;
    for (final token in tokens) {
      if (TextNormalizer.isCurrencyWord(token) ||
          _currencyWords.contains(token) ||
          BengaliNumberParser.isNumberWord(token)) {
        moneySignal = true;
        break;
      }
    }
    if (!moneySignal) return false;
    // And at least one amount-like or wallet-type token.
    return tokens.any(BengaliNumberParser.isNumberWord) ||
        tokens.any(_currencyWords.contains) ||
        _walletTypeTokenPresent(tokens);
  }

  static bool _walletTypeTokenPresent(List<String> tokens) {
    for (final aliases in WalletAliasMatcher.typeAliases.values) {
      for (final alias in aliases) {
        if (tokens.contains(TextNormalizer.canonical(alias))) {
          return true;
        }
      }
    }
    return false;
  }

  /// Resolves the wallet to use. Prefers the first single unambiguous mention.
  static WalletCandidate? _resolveWallet(
    List<WalletMatch> matches,
    List<WalletCandidate> wallets,
  ) {
    for (final match in matches) {
      if (match.isResolved) {
        final id = match.resolvedId!;
        return wallets.where((w) => w.id == id).firstOrNull;
      }
    }
    return null;
  }

  /// Builds a short description from the tokens around the amount.
  static String _extractDescription(
    NormalizedText text,
    AmountMatch amountMatch,
  ) {
    final tokens = text.tokens;
    final start = amountMatch.startToken;
    final end = amountMatch.endToken;
    final before =
        start > 0 ? tokens.sublist(0, start).reversed.take(3) : <String>[];
    final after = end < tokens.length ? tokens.sublist(end).take(3) : <String>[];
    final parts = <String>[]..addAll(before)..addAll(after);
    if (parts.isEmpty) return 'SMS import';
    return parts.join(' ').trim();
  }
}
