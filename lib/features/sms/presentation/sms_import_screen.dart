/// Screen for reviewing and confirming SMS messages pending import.
///
/// Lists every `sms_import_records` row whose status is `pending`, lets the
/// user confirm (create the ledger transaction), edit or skip each one, and
/// shows a count banner on the dashboard via `pendingCountProvider`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/widgets/app_widgets.dart';
import '../../../core/errors/app_exception.dart';
import '../../../data/local/app_database.dart' as local;
import '../application/sms_import_service.dart';

/// Stream of pending import records, newest first.
final pendingSmsProvider = StreamProvider<List<local.SmsImportRecordRow>>(
  (ref) => ref.watch(smsRepositoryProvider).watchPending(),
);

/// Number of pending imports, used by the dashboard banner.
final pendingSmsCountProvider = Provider<int>((ref) {
  final async = ref.watch(pendingSmsProvider);
  return async.value?.length ?? 0;
});

/// Review queue for SMS messages waiting to be imported into the ledger.
class SmsImportScreen extends ConsumerWidget {
  const SmsImportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('SMS import')),
      body: AsyncView<List<local.SmsImportRecordRow>>(
        value: ref.watch(pendingSmsProvider),
        loadingMessage: 'Loading pending messages…',
        emptyMessage: 'No pending SMS messages',
        emptyIcon: Icons.sms_outlined,
        empty: const EmptyState(
          icon: Icons.sms_outlined,
          title: 'No pending SMS messages',
          message: 'Incoming financial SMS messages appear here for review.',
        ),
        isEmpty: (records) => records.isEmpty,
        builder: (records) => ListView.builder(
          itemCount: records.length,
          itemBuilder: (context, index) {
            final record = records[index];
            return _RecordTile(
              record: record,
              onConfirm: () => _confirm(context, ref, record),
              onSkip: () => _skip(context, ref, record),
            );
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _refresh(ref),
        icon: const Icon(Icons.refresh),
        label: const Text('Check for new SMS'),
      ),
    );
  }

  Future<void> _confirm(
    BuildContext context,
    WidgetRef ref,
    local.SmsImportRecordRow record,
  ) async {
    try {
      await ref.read(smsImportServiceProvider).confirmRecord(record.id);
      if (!context.mounted) return;
      showAppMessage(context, 'Imported into your ledger');
    } on AppException catch (error) {
      if (!context.mounted) return;
      showAppMessage(context, error.message);
    }
  }

  Future<void> _skip(
    BuildContext context,
    WidgetRef ref,
    local.SmsImportRecordRow record,
  ) async {
    try {
      await ref.read(smsRepositoryProvider).markSkipped(record.id);
      if (!context.mounted) return;
      showAppMessage(context, 'Skipped');
    } on AppException catch (error) {
      if (!context.mounted) return;
      showAppMessage(context, error.message);
    }
  }

  Future<void> _refresh(WidgetRef ref) async {
    // The receiver writes new records directly; this is a placeholder for a
    // manual poll where the platform does not deliver a broadcast.
    await Future<void>.delayed(const Duration(seconds: 1));
    ref.invalidate(pendingSmsProvider);
  }
}

/// One pending import row with confirm / skip actions.
class _RecordTile extends ConsumerWidget {
  const _RecordTile({
    required this.record,
    required this.onConfirm,
    required this.onSkip,
  });

  final local.SmsImportRecordRow record;
  final VoidCallback onConfirm;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = record.status;
    final type = record.parsedType;
    final amount = record.amountPoisha;
    final wallet = record.walletId ?? '—';
    final category = record.categoryId ?? '—';

    return ListTile(
      leading: const Icon(Icons.sms),
      title: Text(
        record.address ?? 'Unknown sender',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            record.body,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          _MetaRow(
            label: 'Amount',
            value: amount == null ? '—' : '${amount ~/ 100}.${amount.abs() % 100}',
          ),
          _MetaRow(label: 'Type', value: type?.name ?? '—'),
          _MetaRow(label: 'Wallet', value: wallet),
          _MetaRow(label: 'Category', value: category),
        ],
      ),
      trailing: status == local.SmsImportStatus.pending
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: onSkip,
                  child: const Text('Skip'),
                ),
                ElevatedButton(
                  onPressed: onConfirm,
                  child: const Text('Import'),
                ),
              ],
            )
          : const Icon(Icons.check, color: Colors.green),
    );
  }
}

/// A small label/value row used inside a record tile.
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: const TextStyle(fontSize: 11)),
        ),
        Expanded(
          child: Text(value, style: const TextStyle(fontSize: 11)),
        ),
      ],
    );
  }
}
