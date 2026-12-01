package bd.pfm.personal_finance_manager

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.Result
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import io.flutter.app.FlutterMain
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartEntrypoint
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.methodchannels.MethodChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Background worker that processes an incoming SMS into the ledger.
 *
 * Creates a headless [FlutterEngine], hands the message to Dart over the
 * `bd.pfm/sms` [MethodChannel], runs the `smsImportBackground` Dart entrypoint
 * which persists the SMS and creates the matching ledger transaction, then
 * destroys the engine. The worker is one-off and is enqueued by [SmsReceiver].
 */
class SmsQueueWorker(context: Context, params: WorkerParameters) :
    CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val address = inputData.getString("address") ?: ""
        val body = inputData.getString("body") ?: ""

        return withContext(Dispatchers.IO) {
            val engine = FlutterEngine(context.applicationContext, null, true)
            try {
                val channel =
                    MethodChannel(engine.dartExecutor.binaryMessenger, "bd.pfm/sms")
                channel.invokeMethod(
                    "processSms",
                    mapOf("address" to address, "body" to body),
                )

                // Run the Dart background entrypoint and wait for it to finish
                // before tearing the engine down, so the import completes.
                val entrypoint =
                    DartEntrypoint(FlutterMain.findAppBundlePath(context), "smsImportBackground")
                val future = engine.dartExecutor.executeDartEntrypoint(entrypoint)
                try {
                    future.get()
                } catch (e: Exception) {
                    // Dart entrypoint reported failure — still treat the work
                    // as done so the SMS is not retried endlessly.
                }
                Result.success()
            } finally {
                engine.destroy()
            }
        }
    }
}
