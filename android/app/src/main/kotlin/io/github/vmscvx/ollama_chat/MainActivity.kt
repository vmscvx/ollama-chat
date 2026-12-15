package io.github.vmscvx.ollama_chat

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val agentPython by lazy { AgentPython(this) }
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ollama_chat/agent")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "runPython" -> {
                    val session = call.argument<String>("session")
                    val code = call.argument<String>("code")
                    if (session == null || code == null) {
                        result.error("BAD_ARGUMENTS", "Не передан скрипт Python.", null)
                    } else {
                        agentPython.run(session, code, result)
                    }
                }
                "closePython" -> {
                    agentPython.close(call.argument<String>("session"))
                    result.success(null)
                }
                "openSource" -> {
                    val url = Uri.parse(call.argument<String>("url").orEmpty())
                    try {
                        if (url.scheme !in listOf("https", "http") || url.host.isNullOrEmpty()) {
                            result.success(false)
                        } else {
                            startActivity(Intent(Intent.ACTION_VIEW, url))
                            result.success(true)
                        }
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        channel?.setMethodCallHandler(null)
        channel = null
        agentPython.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
