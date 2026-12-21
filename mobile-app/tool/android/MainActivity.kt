package samar

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Written by tool/setup_platforms.dart. The other side is lib/core/background.dart. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        KeepAliveService.channels(this) // ready before the first push names one of them
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "samar/background").apply {
            setMethodCallHandler { call, result ->
                fun text(name: String) = call.argument<String>(name) ?: ""
                when (call.method) {
                    "start" -> result.success(KeepAliveService.start(this@MainActivity, text("title"), text("text")))
                    "stop" -> result.success(KeepAliveService.stop(this@MainActivity))
                    "minimize" -> result.success(moveTaskToBack(true))
                    "notice" -> {
                        KeepAliveService.notice(this@MainActivity, text("tag"), text("title"), text("text"), text("route"), text("channel").ifEmpty { "arrivals" })
                        result.success(null)
                    }
                    "firstRoute" -> {
                        result.success(intent?.getStringExtra(KeepAliveService.ROUTE))
                        intent?.removeExtra(KeepAliveService.ROUTE)
                    }
                    "settings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
                        result.success(null)
                    }
                    "close" -> {
                        // Out for good: the connection and its notice end with the app.
                        KeepAliveService.stop(this@MainActivity)
                        result.success(true)
                        finishAndRemoveTask()
                    }
                    "ready" -> result.success(true)
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** A notice was tapped while the app was behind others. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val route = intent.getStringExtra(KeepAliveService.ROUTE) ?: return
        intent.removeExtra(KeepAliveService.ROUTE)
        channel?.invokeMethod("open", route)
    }
}
