package com.clei.clei_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Serviço em primeiro plano que mantém o app (e as sessões SSH) vivo
 * enquanto houver terminais abertos, com uma notificação fixa.
 */
class TerminalService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val count = intent?.getIntExtra("count", 1) ?: 1
        val n = build(this, count)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ID, n)
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val ID = 7
        private const val CHANNEL = "ssh_sessions"

        private fun build(c: Context, count: Int): Notification {
            val nm = c.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(CHANNEL) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL, Lang.t(c, "Sessões SSH", "SSH sessions"), NotificationManager.IMPORTANCE_LOW).apply {
                        description = Lang.t(c, "Mantém os terminais conectados em segundo plano", "Keeps terminals connected in the background")
                        setShowBadge(false)
                    })
            }
            val open = PendingIntent.getActivity(
                c, 0, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else
                @Suppress("DEPRECATION") Notification.Builder(c)
            return b.setSmallIcon(R.drawable.ic_stat_terminal)
                .setContentTitle("Clei Server")
                .setContentText(if (count == 1) Lang.t(c, "1 sessão SSH ativa", "1 active SSH session")
                    else Lang.t(c, "$count sessões SSH ativas", "$count active SSH sessions"))
                .setOngoing(true)
                .setContentIntent(open)
                .build()
        }

        fun update(c: Context, count: Int) {
            val i = Intent(c, TerminalService::class.java)
            if (count <= 0) {
                c.stopService(i)
                return
            }
            i.putExtra("count", count)
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i)
        }
    }
}
