package dev.ccgram.ccgram

import android.app.UiModeManager
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hands links of CCGram's own scheme (ccg://…) to Dart over "ccgram/links", as
 * AppLinks in AppDelegate.swift does on iOS: "initial" answers the link that
 * launched the app, "open" passes on the ones that come while it runs.
 *
 * "ccgram/appearance" passes on the appearance chosen in 外观 ("light", "dark" or
 * "system"), so the launch screen and the system's own screens follow it, as
 * AppAppearance does on iOS. Android 12 and later only; earlier ones keep the
 * phone's.
 */
class MainActivity : FlutterActivity() {
    private var links: MethodChannel? = null
    private var pending: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = linkOf(intent)
        links = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ccgram/links").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ccgram/appearance").setMethodCallHandler { call, result ->
            if (call.method != "set" || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val mode = when (call.arguments) {
                "light" -> UiModeManager.MODE_NIGHT_NO
                "dark" -> UiModeManager.MODE_NIGHT_YES
                else -> UiModeManager.MODE_NIGHT_AUTO
            }
            getSystemService(UiModeManager::class.java).setApplicationNightMode(mode)
            result.success(null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        linkOf(intent)?.let { links?.invokeMethod("open", it) }
    }

    private fun linkOf(intent: Intent?): String? = intent?.data?.takeIf { it.scheme == "ccg" }?.toString()
}
