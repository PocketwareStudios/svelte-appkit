package dev.svelteappkit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import org.json.JSONArray

/**
 * Keeps the app's process alive while it hosts something (a local server a band connects to) and the
 * user has switched to another app or locked the phone: a foreground service with an ongoing
 * notification, a partial wake lock and a Wi-Fi lock. JS asks for it through `svelte-appkit/device`:
 * `keepRunning(true, { title, text })`, `keepRunning(false)`.
 *
 * The service keeps the process alive, not the activity: if the user swipes the app away the JS runtime
 * is gone, so the app should call [KeepRunning.stop] from its activity's `onDestroy` (when finishing).
 * The notification has a Stop button; the module then emits `stopped` to JS.
 *
 * Android 13+ hides the notification (not the service) until the app has the notification permission.
 */
object KeepRunning {
    internal var onStopped: (() -> Unit)? = null

    fun start(context: Context, title: String, text: String) {
        val intent = Intent(context, KeepRunningService::class.java)
            .putExtra(KeepRunningService.EXTRA_TITLE, title)
            .putExtra(KeepRunningService.EXTRA_TEXT, text)
        context.applicationContext.startForegroundService(intent)
    }

    fun stop(context: Context) {
        context.applicationContext.stopService(Intent(context, KeepRunningService::class.java))
    }
}

/** The built-in `background` native module: `start(title, text)`, `stop()`; event `stopped` (the user pressed Stop). */
internal class BackgroundModule : NativeModule {
    override val name = "background"
    private var host: ModuleHost? = null

    override fun attach(host: ModuleHost) {
        this.host = host
        KeepRunning.onStopped = { host.emit("stopped") }
    }

    override fun call(method: String, args: JSONArray, reply: ModuleReply) {
        val activity = host?.activity ?: return reply.reject("unavailable", "no activity")
        when (method) {
            "start" -> try {
                KeepRunning.start(activity, args.optString(0, "").ifEmpty { activity.applicationInfo.loadLabel(activity.packageManager).toString() }, args.optString(1, ""))
                reply.resolve()
            } catch (e: Exception) {
                // e.g. ForegroundServiceStartNotAllowedException when the app isn't in front
                reply.reject("start", e.message ?: "the system refused to start the service")
            }
            "stop" -> {
                KeepRunning.stop(activity)
                reply.resolve()
            }
            else -> reply.reject("unknown-method", "the background module has no method \"$method\"")
        }
    }
}

class KeepRunningService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            KeepRunning.onStopped?.invoke()
            stopSelf()
            return START_NOT_STICKY
        }
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Running"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: ""
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Running in the background", NotificationManager.IMPORTANCE_LOW))
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val stop = PendingIntent.getService(
            this, 1, Intent(this, KeepRunningService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.stat_notify_sync)
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Stop", stop).build())
            .build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NOTIFICATION_ID, notification) // the type is only checked from Android 14
        acquireLocks()
        return START_NOT_STICKY
    }

    private fun acquireLocks() {
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "svelteappkit:keep-running").apply { setReferenceCounted(false); acquire() }
        }
        if (wifiLock == null) {
            wifiLock = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF, "svelteappkit:keep-running").apply { setReferenceCounted(false); acquire() }
        }
    }

    override fun onDestroy() {
        wakeLock?.takeIf { it.isHeld }?.release()
        wifiLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
        wifiLock = null
        super.onDestroy()
    }

    companion object {
        internal const val EXTRA_TITLE = "title"
        internal const val EXTRA_TEXT = "text"
        internal const val ACTION_STOP = "dev.svelteappkit.STOP_KEEP_RUNNING"
        private const val CHANNEL = "svelteappkit.keep-running"
        private const val NOTIFICATION_ID = 0x5A01
    }
}
