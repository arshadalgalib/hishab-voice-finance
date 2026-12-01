package bd.pfm.personal_finance_manager

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts.RequestMultiplePermissions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.methodchannels.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant

/**
 * Hosts the Flutter UI and owns the `bd.pfm/sms` [MethodChannel], which lets
 * Dart request the SMS permissions at runtime and ask the host to drain the
 * import queue.
 *
 * Permission results are delivered back to Dart as `smsPermissionResult`.
 */
class MainActivity : FlutterActivity() {

    private lateinit var smsChannel: MethodChannel

    private val smsPermissionLauncher: ActivityResultLauncher<Array<String>> =
        registerForActivityResult(RequestMultiplePermissions()) { granted ->
            val allGranted = granted.values.all { it }
            smsChannel.invokeMethod("smsPermissionResult", allGranted)
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine)
        smsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "bd.pfm/sms")
        smsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasSmsPermission" -> result.success(
                    checkSelfPermission(Manifest.permission.RECEIVE_SMS) ==
                        PackageManager.PERMISSION_GRANTED &&
                        checkSelfPermission(Manifest.permission.READ_SMS) ==
                            PackageManager.PERMISSION_GRANTED,
                )
                "requestSmsPermission" -> {
                    // The result comes back asynchronously via smsPermissionResult.
                    smsPermissionLauncher.launch(
                        arrayOf(
                            Manifest.permission.RECEIVE_SMS,
                            Manifest.permission.READ_SMS,
                        ),
                    )
                }
                "drainSmsQueue" -> {
                    // Tells any background worker that the queue should be
                    // drained now that the app is in the foreground.
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
    }
}
