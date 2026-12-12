package nl.niek.dashboardcompanion

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var discovery: HomeAssistantDiscovery? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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

    override fun onStop() {
        discovery?.stop()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        discovery?.stop()
        discovery = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
