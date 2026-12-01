package bd.pfm.personal_finance_manager

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.telephony.SmsMessage
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager

/**
 * Receives `SMS_RECEIVED` broadcasts and enqueues a one-off [SmsQueueWorker]
 * so the message is imported into the ledger without keeping the UI process
 * busy.
 *
 * Declared in [AndroidManifest.xml] with `RECEIVE_SMS`; granted at runtime via
 * the `bd.pfm/sms` [MethodChannel] from Flutter.
 */
class SmsReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != "android.provider.Telephony.SMS_RECEIVED") return

        val bundle: Bundle? = intent.extras ?: return
        val pdus = bundle["pdus"] as? Array<*> ?: return
        var messages = emptyList<SmsMessage>()
        try {
            messages = pdus.mapIndexed { index, pdu ->
                val format = bundle["format"] as? String
                when {
                    format != null ->
                        SmsMessage.createFromPdu(pdu as ByteArray, format)
                    else -> SmsMessage.createFromPdu(pdu as ByteArray)
                }
            }
        } catch (e: Exception) {
            // Malformed PDU — nothing safe to do.
            return
        }

        // Enqueue one worker per distinct sender/body pair so the same message
        // is not processed twice if the broadcast is redelivered.
        val workManager = WorkManager.getInstance(context)
        for (message in messages) {
            val body = message.messageBody ?: continue
            val address = message.originatingAddress
            val request = OneTimeWorkRequest.Builder(SmsQueueWorker::class.java)
                .setInputData(
                    androidx.work.Data.Builder()
                        .putString("address", address)
                        .putString("body", body)
                        .build(),
                )
                .build()
            workManager.enqueueUniqueWork(
                "sms-import-${address.hashCode()}",
                ExistingWorkPolicy.KEEP,
                request,
            )
        }
    }
}
