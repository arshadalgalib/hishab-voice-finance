/// Background entrypoint for processing SMS messages when the Flutter UI is
/// not running.
///
/// Invoked from the Android side via
/// `FlutterEngine.executeDartEntrypoint(DartEntrypoint(bundlePath, "smsImportBackground"))`.
/// The host sends one `processSms` call over the `bd.pfm/sms` MethodChannel
/// with the message `address` and `body`; this entrypoint persists the SMS and
/// creates the matching ledger transaction, then signals completion.
///
/// No Flutter widgets or Riverpod scope are used here — the database and
/// services are constructed directly, so a headless engine is enough.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:personal_finance_manager/core/utils/id_generator.dart';
import 'package:personal_finance_manager/data/local/app_database.dart';
import 'package:personal_finance_manager/data/local/connection.dart';
import 'package:personal_finance_manager/data/repositories/category_repository.dart';
import 'package:personal_finance_manager/data/repositories/settings_repository.dart';
import 'package:personal_finance_manager/data/repositories/transaction_repository.dart';
import 'package:personal_finance_manager/data/repositories/wallet_repository.dart';
import 'package:personal_finance_manager/features/sms/application/sms_import_service.dart';
import 'package:personal_finance_manager/features/sms/data/sms_repository.dart';
import 'package:personal_finance_manager/features/sms/domain/sms_models.dart';

const String kSmsChannel = 'bd.pfm/sms';
const String kSmsEntrypoint = 'smsImportBackground';

/// Top-level entrypoint executed by the background FlutterEngine.
///
/// Marked as a VM entry point so the Dart compiler keeps it even though nothing
/// in the app references it directly (the Android side invokes it by name).
@pragma('vm:entry-point')
Future<void> smsImportBackground() async {
  final channel = MethodChannel(kSmsChannel);
  final completer = Completer<void>();

  // Open the real (file-backed) database. `beforeOpen` enables foreign keys.
  final db = AppDatabase(openAppDatabaseConnection());

  channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'processSms':
        final arguments = call.arguments as? Map<dynamic, dynamic>;
        final address = arguments?['address'] as String?;
        final body = arguments?['body'] as String?;
        if (body == null || body.isEmpty) {
          completer.complete();
          return null;
        }
        try {
          await _importSms(db, address: address, body: body);
        } finally {
          completer.complete();
        }
        return null;
      default:
        return null;
    }
  });

  await completer.future;
  await db.close();
}

Future<void> _importSms(
  AppDatabase db, {
  String? address,
  required String body,
}) async {
  final settingsRepository = SettingsRepository(db);
  final wallets = WalletRepository(
    db: db,
    settings: settingsRepository,
    ids: const UuidGenerator(),
    clock: const SystemClock(),
  );
  final categories = CategoryRepository(
    db: db,
    ids: const UuidGenerator(),
    clock: const SystemClock(),
  );
  final transactions = TransactionRepository(db);
  final transactionService = TransactionService(
    db: db,
    transactions: transactions,
    wallets: wallets,
    categories: categories,
    ids: const UuidGenerator(),
    clock: const SystemClock(),
  );
  final smsRepository = SmsRepository(db: db);
  final smsService = SmsImportService(
    db: db,
    smsRepository: smsRepository,
    transactionService: transactionService,
    wallets: wallets,
    categories: categories,
    ids: const UuidGenerator(),
    clock: const SystemClock(),
    settings: settingsRepository,
  );

  final message = SmsMessage(
    platformId: '',
    address: address,
    body: body,
    receivedAt: DateTime.now(),
  );

  await smsService.importMessage(message);
}
