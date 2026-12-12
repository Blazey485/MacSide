package com.macside.android

import android.app.Notification
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.runBlocking

/**
 * Foreground service that polls GET /status every 5s and alerts (vibration +
 * high-importance notification) when the Mac sends a phone ping.
 *
 * Ping handling mirrors the browser panel exactly (panel.js
 * handlePhonePing/rememberPingId):
 *  - active ping with a new id  -> remember id, ring/alert;
 *  - inactive/expired ping      -> silently remember the id, no alert;
 *  - id 0 is never remembered (lastPingId defaults to 0).
 *
 * Started/stopped only from the config screen while the app is in the
 * foreground (Android 12+ forbids starting foreground services from the
 * background). Returns START_NOT_STICKY: if the system kills it, the user
 * restarts it from the app instead of a disallowed background restart.
 */
class PingListenerService : Service() {

    private val store by lazy { ConfigStore(applicationContext) }
    private val client = MacSideClient()

    @Volatile
    private var running = false

    @Volatile
    private var workerThread: Thread? = null

    @Volatile
    private var stopStatePersisted = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannels()
        // Must call startForeground promptly after startForegroundService().
        showForegroundNotification(serverName = null, stateText = "Starting listener…")
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        showForegroundNotification(serverName = null, stateText = "Starting listener…")
        if (!running) {
            running = true
            stopStatePersisted = false
            workerThread = Thread({ pollLoop() }, "macside-ping-poller").apply {
                isDaemon = false
                start()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        workerThread?.interrupt()
        try {
            workerThread?.join(1_000)
        } catch (_: InterruptedException) {
        }
        workerThread = null
        if (!stopStatePersisted) {
            try {
                runBlocking { store.setListenerState(false, "Listener stopped.") }
            } catch (_: Exception) {
            }
        }
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun pollLoop() {
        var backoffMs = BASE_DELAY_MS
        var consecutive401 = 0

        while (running && !Thread.currentThread().isInterrupted) {
            var sleepMs = BASE_DELAY_MS
            try {
                val config = runBlocking { store.snapshot() }
                if (config.baseUrl.isBlank() || config.token.isEmpty()) {
                    persistStatus("Not configured — open MacSide and save your Mac.")
                    sleepMs = backoffMs
                    backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
                } else {
                    when (val result = client.fetchStatus(config.baseUrl, config.token)) {
                        is MacSideClient.StatusResult.Ok -> {
                            consecutive401 = 0
                            backoffMs = BASE_DELAY_MS
                            handlePing(config.lastPingId, result)
                            val status = "Last check ${nowTime()} — OK (${config.name.ifBlank { "MacSide" }})"
                            persistStatus(status)
                            showForegroundNotification(config.name, "Listening for pings · $status")
                        }
                        is MacSideClient.StatusResult.Unauthorized -> {
                            consecutive401++
                            if (consecutive401 >= MAX_CONSECUTIVE_401) {
                                val status =
                                    "Stopped — sign-in rejected (401). Open MacSide to fix the token."
                                persistStatus(status, running = false)
                                stopStatePersisted = true
                                postSignInRejected()
                                running = false
                                stopSelf()
                                return
                            }
                            val status =
                                "Last check ${nowTime()} — sign-in rejected (401, attempt $consecutive401/$MAX_CONSECUTIVE_401)"
                            persistStatus(status)
                            showForegroundNotification(
                                config.name,
                                "Sign-in rejected (401) — check the token in MacSide"
                            )
                        }
                        is MacSideClient.StatusResult.Unreachable -> {
                            consecutive401 = 0
                            val status =
                                "Last check ${nowTime()} — unreachable (${result.message}); retrying in ${backoffMs / 1000}s"
                            persistStatus(status)
                            showForegroundNotification(
                                config.name,
                                "Cannot reach the Mac — retrying in ${backoffMs / 1000}s"
                            )
                            sleepMs = backoffMs
                            backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
                        }
                        is MacSideClient.StatusResult.HttpError -> {
                            consecutive401 = 0
                            val status =
                                "Last check ${nowTime()} — HTTP ${result.code} (${result.message}); retrying in ${backoffMs / 1000}s"
                            persistStatus(status)
                            showForegroundNotification(
                                config.name,
                                "Mac returned HTTP ${result.code} — retrying in ${backoffMs / 1000}s"
                            )
                            sleepMs = backoffMs
                            backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
                        }
                    }
                }
            } catch (_: InterruptedException) {
                return
            } catch (e: Exception) {
                consecutive401 = 0
                try {
                    persistStatus(
                        "Last check ${nowTime()} — error (${e.javaClass.simpleName}); retrying in ${backoffMs / 1000}s"
                    )
                } catch (_: Exception) {
                }
                sleepMs = backoffMs
                backoffMs = (backoffMs * 2).coerceAtMost(MAX_BACKOFF_MS)
            }

            try {
                Thread.sleep(sleepMs)
            } catch (_: InterruptedException) {
                return
            }
        }
    }

    /**
     * Panel-faithful ping handling: remember a new id silently when the ping
     * is inactive/expired; ring only when active with a new id.
     */
    private fun handlePing(lastPingId: Long, result: MacSideClient.StatusResult.Ok) {
        val id = result.pingId
        if (id == 0L || id == lastPingId) return
        runBlocking { store.setLastPingId(id) }
        if (!result.pingActive) return
        vibratePing()
        postPingNotification(id, result.pingMessage)
    }

    private fun persistStatus(status: String, running: Boolean = true) {
        runBlocking { store.setListenerState(running, status) }
    }

    private fun nowTime(): String =
        SimpleDateFormat("HH:mm:ss", Locale.US).format(Date())

    private fun vibrationPattern() {
        val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
        if (vibrator?.hasVibrator() == true) {
            vibrator.vibrate(
                VibrationEffect.createWaveform(
                    longArrayOf(300, 150, 300, 150, 600),
                    -1
                )
            )
        }
    }

    private fun vibratePing() = vibrationPattern()

    private fun createChannels() {
        val manager = getSystemService(NotificationManager::class.java)

        val pings = NotificationChannel(
            CHANNEL_PINGS,
            "Mac pings",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Alerts when your Mac pings this phone"
            val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            setSound(
                sound,
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
        }
        manager.createNotificationChannel(pings)

        val listener = NotificationChannel(
            CHANNEL_LISTENER,
            "Ping listener",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Persistent notification for the background ping listener"
            setSound(null, null)
        }
        manager.createNotificationChannel(listener)
    }

    private fun mainActivityIntent(requestCode: Int): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    // FOREGROUND_SERVICE_TYPE_SPECIAL_USE only exists on API 34+; the
    // constant is inlined at compile time, but passing its bit to older
    // platforms (API 29-33) would be meaningless, so gate it by SDK level
    // and use the legacy 2-arg startForeground below API 34.
    @SuppressLint("InlinedApi")
    private fun showForegroundNotification(serverName: String?, stateText: String) {
        val notification = foregroundNotification(serverName, stateText)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID_FOREGROUND,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID_FOREGROUND, notification)
        }
    }

    private fun foregroundNotification(serverName: String?, stateText: String): Notification {
        return NotificationCompat.Builder(this, CHANNEL_LISTENER)
            .setSmallIcon(R.drawable.ic_stat_macside)
            .setContentTitle(serverName?.ifBlank { null } ?: "MacSide")
            .setContentText(stateText)
            .setStyle(NotificationCompat.BigTextStyle().bigText(stateText))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setContentIntent(mainActivityIntent(REQUEST_MAIN))
            .build()
    }

    private fun postPingNotification(pingId: Long, message: String) {
        val text = message.ifBlank { "Your Mac is pinging this phone." }
        val panelIntent = Intent(this, PanelActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            REQUEST_PANEL,
            panelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, CHANNEL_PINGS)
            .setSmallIcon(R.drawable.ic_stat_macside)
            .setContentTitle("Ping from your Mac")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()
        val id = NOTIFICATION_ID_PING_BASE + (pingId % 100_000L).toInt()
        getSystemService(NotificationManager::class.java).notify(id, notification)
    }

    private fun postSignInRejected() {
        val notification = NotificationCompat.Builder(this, CHANNEL_PINGS)
            .setSmallIcon(R.drawable.ic_stat_macside)
            .setContentTitle("MacSide sign-in rejected — open the app")
            .setContentText("The Mac rejected the stored token (401). Open MacSide and check the server and token.")
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("The Mac rejected the stored token (401). Open MacSide and check the server and token.")
            )
            .setAutoCancel(true)
            .setContentIntent(mainActivityIntent(REQUEST_MAIN))
            .build()
        getSystemService(NotificationManager::class.java)
            .notify(NOTIFICATION_ID_SIGN_IN_REJECTED, notification)
    }

    companion object {
        private const val CHANNEL_PINGS = "pings"
        private const val CHANNEL_LISTENER = "macside_listener"

        private const val NOTIFICATION_ID_FOREGROUND = 1001
        private const val NOTIFICATION_ID_PING_BASE = 2000
        private const val NOTIFICATION_ID_SIGN_IN_REJECTED = 3001

        private const val REQUEST_MAIN = 10
        private const val REQUEST_PANEL = 11

        private const val BASE_DELAY_MS = 5_000L
        private const val MAX_BACKOFF_MS = 30_000L
        private const val MAX_CONSECUTIVE_401 = 3

        /** Must be called while the app is in the foreground. */
        fun start(context: Context) {
            val intent = Intent(context, PingListenerService::class.java)
            ContextCompat.startForegroundService(context, intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, PingListenerService::class.java))
        }
    }
}
