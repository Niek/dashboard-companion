package nl.niek.dashboardcompanion

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var discovery: HomeAssistantDiscovery? = null
    private var startupRequest: MethodChannel.Result? = null

    private companion object {
        const val STARTUP_ACCESS = 7301
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dashboard/startup")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getEnabled" -> result.success(PanelBootReceiver.enabled(this))
                    "setEnabled" -> result.success(PanelBootReceiver.setEnabled(this, call.arguments == true))
                    "requestAccess" -> requestStartupAccess(result)
                    else -> result.notImplemented()
                }
            }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dashboard/discovery")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    discovery?.stop()
                    discovery = HomeAssistantDiscovery(this) { entries ->
                        channel.invokeMethod("found", entries.map {
                            mapOf("name" to it.name, "version" to it.version,
                                "url" to it.url, "external" to it.externalUrl)
                        })
                    }.also { it.start() }
                }
                "stop" -> discovery?.stop()
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    private fun requestStartupAccess(result: MethodChannel.Result) {
        if (startupRequest != null) {
            result.error("busy", "Startup settings already open", null)
            return
        }
        val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
        try {
            startActivityForResult(intent, STARTUP_ACCESS)
            startupRequest = result
        } catch (_: ActivityNotFoundException) {
            result.error("unavailable", "Display over other apps is unavailable", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != STARTUP_ACCESS) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = startupRequest ?: return
        startupRequest = null
        // Settings doesn't report a grant through resultCode. Check access again.
        result.success(PanelBootReceiver.setEnabled(this, true))
    }

    override fun onStop() {
        discovery?.stop()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        startupRequest = null
        discovery?.stop()
        discovery = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
