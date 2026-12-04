package com.clei.clei_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/** Notificações de progresso das tarefas de arquivos (downloads, envios, cópias...). */
object TaskNotifier {
    private const val CHANNEL = "file_tasks"

    fun show(c: Context, id: Int, title: String, text: String, percent: Int, done: Boolean, error: Boolean) {
        val nm = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, Lang.t(c, "Transferências de arquivos", "File transfers"), NotificationManager.IMPORTANCE_LOW).apply {
                    description = Lang.t(c, "Progresso de downloads, envios e cópias", "Progress of downloads, uploads and copies")
                    setShowBadge(false)
                })
        }
        val open = PendingIntent.getActivity(
            c, 0, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else
            @Suppress("DEPRECATION") Notification.Builder(c)
        b.setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setOnlyAlertOnce(true)
            .setColor(0xFF0D9488.toInt())
        if (done) {
            b.setSmallIcon(R.drawable.ic_stat_clei)
                .setOngoing(false)
                .setAutoCancel(true)
        } else {
            b.setSmallIcon(android.R.drawable.stat_sys_download)
                .setOngoing(true)
                .setProgress(100, percent.coerceIn(0, 100), percent < 0)
        }
        try {
            nm.notify(1000 + id, b.build())
        } catch (_: SecurityException) {
            // Sem permissão de notificação: o progresso continua visível dentro do app.
        }
    }
}
