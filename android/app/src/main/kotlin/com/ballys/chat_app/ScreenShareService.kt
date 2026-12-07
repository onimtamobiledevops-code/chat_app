package com.ballys.chat_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Android only lets an app capture the screen (MediaProjection) while a
 * foreground service of type mediaProjection runs, and from Android 14 only
 * one started after the user agreed to share. Its notification says the
 * screen is being shared and can stop it, as WhatsApp's does.
 */
class ScreenShareService : Service() {
    companion object {
        private const val TAG = "ScreenShareService"
        private const val CHANNEL = "screen_share"
        private const val NOTIFICATION_ID = 4102
        private const val ACTION_STOP = "com.ballys.chat_app.STOP_SCREEN_SHARE"

        /** Told whether the service made it to the foreground. */
        private var onStarted: ((Boolean) -> Unit)? = null

        /** The notification's "Stop sharing": the call stops sharing. */
        var onStopAsked: (() -> Unit)? = null

        fun start(context: Context, done: (Boolean) -> Unit) {
            onStarted?.invoke(false)
            onStarted = done
            try {
                context.startForegroundService(Intent(context, ScreenShareService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "Couldn't start: ${e.message}")
                onStarted = null
                done(false)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ScreenShareService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            val stop = onStopAsked
            if (stop != null) stop() else stopSelf()
            return START_NOT_STICKY
        }
        val started = try {
            val notification = notification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "Couldn't go to the foreground: ${e.message}")
            stopSelf()
            false
        }
        onStarted?.invoke(started)
        onStarted = null
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Screen sharing", NotificationManager.IMPORTANCE_LOW),
        )
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, flags)
        }
        val stop = PendingIntent.getService(
            this,
            1,
            Intent(this, ScreenShareService::class.java).setAction(ACTION_STOP),
            flags,
        )
        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_screen_share)
            .setContentTitle("You're sharing your screen")
            .setContentText("Everyone on the call can see your screen.")
            .setOngoing(true)
            .setContentIntent(open)
            .addAction(
                Notification.Action.Builder(
                    Icon.createWithResource(this, R.drawable.ic_screen_share),
                    "Stop sharing",
                    stop,
                ).build(),
            )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }
}
