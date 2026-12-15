package io.github.vmscvx.ollama_chat

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

internal class GenerationService : Service() {
    private var runningId: String? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra(EXTRA_ID)
        if (intent?.action == ACTION_STOP) {
            if (id != null && id == activeId) interrupt(null)
            if (activeId == null) stopSelfResult(startId)
            return START_NOT_STICKY
        }
        if (id == null || id != activeId) {
            if (activeId == null) stopSelfResult(startId)
            return START_NOT_STICKY
        }

        runningId = id
        val started = try {
            val notification = notification(id)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            if (wakeLock?.isHeld != true) {
                wakeLock = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "OllamaChat:Generation")
                    .apply {
                        setReferenceCounted(false)
                        acquire(MAX_WAKE_TIME_MS)
                    }
            }
            true
        } catch (_: RuntimeException) {
            // Foreground chat can still proceed when Android rejects the grant.
            stopSelfResult(startId)
            false
        }
        resolveStart(id, started)
        if (!started && activeId == id) activeId = null
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        interrupt("Android исчерпал лимит фоновой работы.")
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(startId)
    }

    override fun onDestroy() {
        try {
            interrupt("Android остановил фоновую генерацию.")
        } finally {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock = null
            super.onDestroy()
        }
    }

    private fun interrupt(reason: String?) {
        val id = runningId ?: activeId ?: return
        if (id != activeId) return
        resolveStart(id, false)
        activeId = null
        onInterrupted?.invoke(id, reason)
    }

    private fun notification(id: String): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Ответы Ollama", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stop = PendingIntent.getService(
            this, 0,
            Intent(this, GenerationService::class.java)
                .setAction(ACTION_STOP)
                .setData(Uri.fromParts("ollama-generation", id, null))
                .putExtra(EXTRA_ID, id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Ollama Chat")
            .setContentText("Получаю ответ от Ollama")
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .addAction(Notification.Action.Builder(null, "Стоп", stop).build())
            .build()
    }

    companion object {
        private const val EXTRA_ID = "generation_id"
        private const val ACTION_STOP = "io.github.vmscvx.ollama_chat.STOP_GENERATION"
        private const val CHANNEL_ID = "ollama_generation"
        private const val NOTIFICATION_ID = 11434
        private const val MAX_WAKE_TIME_MS = 2L * 60 * 60 * 1000
        private var activeId: String? = null
        private var pendingStart: ((Boolean) -> Unit)? = null
        var onInterrupted: ((String, String?) -> Unit)? = null

        fun begin(context: Context, id: String, onStarted: (Boolean) -> Unit) {
            pendingStart?.invoke(false)
            pendingStart = onStarted
            activeId = id
            val intent = Intent(context, GenerationService::class.java).putExtra(EXTRA_ID, id)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (_: RuntimeException) {
                resolveStart(id, false)
                if (activeId == id) activeId = null
            }
        }

        fun finish(context: Context, id: String? = null) {
            if (id != null && activeId != id) return
            activeId?.let { resolveStart(it, false) }
            activeId = null
            context.stopService(Intent(context, GenerationService::class.java))
        }

        private fun resolveStart(id: String, started: Boolean) {
            if (id != activeId) return
            val callback = pendingStart
            pendingStart = null
            callback?.invoke(started)
        }
    }
}
