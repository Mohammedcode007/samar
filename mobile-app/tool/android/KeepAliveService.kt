package samar

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.net.Uri
import android.provider.Settings
import android.os.Build
import android.os.IBinder

/**
 * Written by tool/setup_platforms.dart. While the app is out of sight this keeps Android from closing its
 * connection. It holds no data of its own, and it ends when the app returns, closes, or is swiped away.
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Android requires the notice even when this call only comes to stop the service.
        val notice = build(this, QUIET, intent?.getStringExtra(TITLE) ?: "", intent?.getStringExtra(TEXT) ?: "", null, 0)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, notice)
        }
        if (intent == null || intent.action == STOP) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        const val ROUTE = "samar.route"
        private const val TITLE = "title"
        private const val TEXT = "text"
        private const val STOP = "stop"
        private const val QUIET = "connection"
        private const val LOUD = "arrivals"
        private const val ID = 1
        private var running = false

        fun start(context: Context, title: String, text: String): Boolean {
            running = send(
                context,
                Intent(context, KeepAliveService::class.java).putExtra(TITLE, title).putExtra(TEXT, text),
            )
            return running
        }

        fun stop(context: Context): Boolean =
            !running || send(context, Intent(context, KeepAliveService::class.java).setAction(STOP))

        /** Android may refuse a service at some moments. The app then goes on without it. */
        private fun send(context: Context, intent: Intent): Boolean = try {
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            true
        } catch (e: IllegalStateException) {
            false
        } catch (e: SecurityException) {
            false
        }

        /** Sounds of lib/fx/sounds.dart and of the server's TONES, each with its own channel. */
        private val TONES = linkedMapOf(
            "pop" to "فرقعة", "bubble" to "فقاعة", "ding" to "دينج", "chirp" to "عصفورة", "drop" to "نقطة مية",
            "chime" to "أجراس", "bell" to "جرس", "harp" to "هارب", "rise" to "صعود", "soft" to "هادية",
        )

        /**
         * Android fixes the sound of a channel once it exists, so each sound has its own channel:
         * samar_<tone>, samar_default (the phone's own sound) and samar_none (silent). The server names one in each push.
         */
        fun channels(context: Context) {
            if (Build.VERSION.SDK_INT < 26) return
            val arabic = context.resources.configuration.locales[0].language == "ar"
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val m = manager(context)
            fun make(id: String, name: String, sound: Uri?) {
                val c = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
                c.setSound(sound, if (sound == null) null else attrs)
                c.enableVibration(true)
                m.createNotificationChannel(c)
            }
            val alerts = if (arabic) "التنبيهات" else "Alerts"
            make("samar_default", "$alerts - ${if (arabic) "صوت الموبايل" else "phone sound"}", Settings.System.DEFAULT_NOTIFICATION_URI)
            make("samar_none", "$alerts - ${if (arabic) "بدون صوت" else "silent"}", null)
            for ((tone, ar) in TONES) {
                val res = context.resources.getIdentifier("tone_$tone", "raw", context.packageName)
                if (res == 0) continue
                make("samar_$tone", "$alerts - ${if (arabic) ar else tone}", Uri.parse("android.resource://${context.packageName}/$res"))
            }
        }

        fun notice(context: Context, tag: String, title: String, text: String, route: String, channel: String = LOUD) {
            try {
                val id = if (channel.startsWith("samar_")) channel.also { channels(context) } else LOUD
                manager(context).notify(tag, 2, build(context, id, title, text, route, tag.hashCode()))
            } catch (e: SecurityException) {
                // Notices are not allowed for this app; the message waits inside it.
            }
        }

        private fun manager(context: Context) = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun build(context: Context, channel: String, title: String, text: String, route: String?, code: Int): Notification {
            val arabic = context.resources.configuration.locales[0].language == "ar"
            if (Build.VERSION.SDK_INT >= 26 && !channel.startsWith("samar_")) {
                val quiet = channel == QUIET
                val name = if (quiet) (if (arabic) "العمل في الخلفية" else "Background connection") else (if (arabic) "الرسائل والتنبيهات" else "Messages and alerts")
                manager(context).createNotificationChannel(
                    NotificationChannel(channel, name, if (quiet) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_HIGH),
                )
            }
            val open = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            if (route != null) open.putExtra(ROUTE, route)
            val tap = PendingIntent.getActivity(context, code, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            @Suppress("DEPRECATION")
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, channel) else Notification.Builder(context)
            return b.setSmallIcon(context.applicationInfo.icon).setContentTitle(title).setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text)).setContentIntent(tap)
                .setOngoing(route == null).setAutoCancel(route != null).build()
        }
    }
}
