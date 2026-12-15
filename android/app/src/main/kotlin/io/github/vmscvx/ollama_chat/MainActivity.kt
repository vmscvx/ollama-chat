package io.github.vmscvx.ollama_chat

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val agentPython by lazy { AgentPython(this) }
    private var channel: MethodChannel? = null
    private var generationChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val background = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ollama_chat/generation_background")
        generationChannel = background
        GenerationService.onInterrupted = { id, reason ->
            background.invokeMethod("interrupt", mapOf("id" to id, "reason" to reason))
        }
        background.setMethodCallHandler { call, result ->
            val id = call.argument<String>("id")
            if (id.isNullOrEmpty()) {
                result.error("BAD_ARGUMENTS", "Не указан идентификатор ответа.", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "start" -> {
                    GenerationService.begin(this, id) { started ->
                        if (started) {
                            result.success(null)
                            offerGenerationNotifications()
                        } else {
                            result.error("BACKGROUND_UNAVAILABLE", "Android не разрешил фоновую работу.", null)
                        }
                    }
                }
                "progress" -> result.success(null)
                "finish" -> {
                    GenerationService.finish(this, id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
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

    private fun offerGenerationNotifications() {
        if (isFinishing || isDestroyed || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val preferences = getPreferences(MODE_PRIVATE)
        if (preferences.getBoolean("generation_notifications_requested", false)) return
        preferences.edit().putBoolean("generation_notifications_requested", true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 114)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        generationChannel?.setMethodCallHandler(null)
        generationChannel = null
        GenerationService.onInterrupted = null
        GenerationService.finish(this)
        channel?.setMethodCallHandler(null)
        channel = null
        agentPython.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
