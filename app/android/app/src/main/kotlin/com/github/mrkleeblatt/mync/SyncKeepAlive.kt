package com.github.mrkleeblatt.mync

import android.app.Activity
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
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Kanal „mync/sync“: hält mync am Leben, solange ein Abgleich läuft – auch
 * bei gesperrtem Bildschirm. Ohne laufende Wiedergabe friert Android die
 * App sonst kurz nach dem Sperren ein, und der Abgleich bricht ab.
 *
 *  - `start(peer)`: Vordergrunddienst (Typ dataSync) mit Benachrichtigung,
 *    dazu Wake-Lock (CPU) und WLAN-Lock. Liefert false, wenn Android den
 *    Dienst nicht erlaubt (z. B. Start aus dem Hintergrund).
 *  - `stop()`: alles wieder freigeben.
 *  - `keepScreenOn(bool)`: Rückfall, wenn der Dienst nicht startet – der
 *    Bildschirm bleibt an, solange mync sichtbar ist.
 */
class SyncKeepAlive(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val peer = call.arguments as? String ?: ""
                val i = Intent(activity, SyncKeepAliveService::class.java)
                    .putExtra("peer", peer)
                try {
                    if (Build.VERSION.SDK_INT >= 26) {
                        activity.startForegroundService(i)
                    } else {
                        activity.startService(i)
                    }
                    result.success(true)
                } catch (e: Exception) {
                    // ForegroundServiceStartNotAllowedException u. a.
                    result.success(false)
                }
            }
            "stop" -> {
                activity.stopService(Intent(activity, SyncKeepAliveService::class.java))
                result.success(null)
            }
            "keepScreenOn" -> {
                val on = call.arguments as? Boolean ?: false
                activity.runOnUiThread {
                    if (on) {
                        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}

class SyncKeepAliveService : Service() {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val peer = intent?.getStringExtra("peer").orEmpty()
        val n = notification(peer)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, n)
        }
        if (wake == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            // höchstens 2 h, falls der Abgleich nie sauber endet
            wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "mync:sync")
                .apply { acquire(2 * 60 * 60 * 1000L) }
        }
        if (wifi == null) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val mode = if (Build.VERSION.SDK_INT >= 29) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifi = wm.createWifiLock(mode, "mync:sync").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        // nach einem Absturz nicht von selbst neu starten
        return START_NOT_STICKY
    }

    /** Android 15: Zeitlimit für dataSync erreicht – sauber beenden. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        wifi?.let { if (it.isHeld) it.release() }
        wifi = null
        super.onDestroy()
    }

    private fun notification(peer: String): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Abgleich", NotificationManager.IMPORTANCE_LOW)
                    .apply { description = "Läuft, solange mync mit einem Gerät abgleicht" },
            )
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(
                this, 0, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val b = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return b.setSmallIcon(R.drawable.ic_stat_mync)
            .setContentTitle(if (peer.isEmpty()) "Abgleich läuft" else "Abgleich mit $peer")
            .setContentText("mync gleicht ab – auch bei gesperrtem Bildschirm")
            .setOngoing(true)
            .setContentIntent(open)
            .build()
    }

    companion object {
        private const val ID = 4711
        private const val CHANNEL = "sync"
    }
}
