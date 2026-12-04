package com.clei.clei_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import com.clei.core.Core
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Busca os alertas dos servidores a cada ~15 min, mesmo com o app fechado.
 *
 * Cada servidor publica os alertas num ntfy próprio (container no servidor,
 * só acessado pela tailnet). Aqui só lemos as mensagens novas e mostramos
 * como notificação; nenhuma senha é usada em segundo plano.
 */
/** Trabalho agendado pelo JobScheduler do Android (sem bibliotecas extras). */
class AlertsJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Thread {
            try {
                AlertsWorker(applicationContext).doWork()
            } catch (t: Throwable) {
                Diagnostics.log("alertas: erro $t")
            }
            jobFinished(params, false)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = false
}

class AlertsWorker(private val ctx: Context) {

    fun doWork() {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val config = JSONObject(prefs.getString("config", "{}") ?: "{}")
        val servers = config.optJSONArray("servers")
        if (servers == null || servers.length() == 0) return

        CoreBridge.ensureCore(ctx)
        // Endereços da rede de casa vão direto, sem a tailnet.
        val local = config.optJSONArray("localHosts")
        Core.setLocalHosts((0 until (local?.length() ?: 0)).joinToString(",") { local!!.getString(it) })
        val needTailnet = config.optBoolean("tailscale", true) &&
            (0 until servers.length()).any { !servers.getJSONObject(it).optBoolean("local", false) }
        if (!needTailnet) {
            for (i in 0 until servers.length()) {
                val s = servers.getJSONObject(i)
                check(prefs, s.getString("id"), s.getString("name"), s.getString("url"), true)
            }
            return
        }
        var startedHere = false
        if (!Core.isRunning()) {
            val host = prefs.getString("hostname", null) ?: return
            try {
                Core.start(ctx.filesDir.resolve("tsnet").absolutePath, host, "", prefs.getString("controlUrl", "") ?: "")
                startedHere = true
            } catch (e: Exception) {
                Diagnostics.log("alertas: tailnet não iniciou: $e")
                return
            }
            for (i in 0 until 45) {
                if (Core.isRunning()) break
                Thread.sleep(1000)
            }
        }
        try {
            if (!Core.isRunning()) {
                Diagnostics.log("alertas: tailnet não conectou")
                return
            }
            for (i in 0 until servers.length()) {
                val s = servers.getJSONObject(i)
                check(prefs, s.getString("id"), s.getString("name"), s.getString("url"), s.optBoolean("local", false))
            }
        } finally {
            if (startedHere && !activityAlive) {
                try { Core.stop() } catch (_: Exception) {}
            }
        }
    }

    /** [local]: servidor só da rede de casa. Fora de casa ele não responde, e isso não é "fora do ar". */
    private fun check(prefs: android.content.SharedPreferences, id: String, name: String, url: String, local: Boolean) {
        val since = prefs.getString("since_$id", null) ?: "1h"
        val fails = prefs.getInt("fails_$id", 0)
        try {
            val body = Core.httpGet("$url/json?poll=1&since=$since", 20)
            var last = since
            for (line in body.lineSequence()) {
                if (line.isBlank()) continue
                val ev = JSONObject(line)
                last = ev.optString("id", last)
                if (ev.optString("event") != "message") continue
                notify(ctx, ev.optString("id").hashCode(), ev.optString("title", name), ev.optString("message"),
                    ev.optInt("priority", 3), name)
            }
            val e = prefs.edit().putString("since_$id", last).putInt("fails_$id", 0)
            if (fails >= DOWN_AFTER) notify(ctx, ("up$id").hashCode(),
                Lang.t(ctx, "$name respondeu de novo", "$name is responding again"),
                Lang.t(ctx, "O servidor voltou a responder na tailnet.", "The server is responding on the tailnet again."), 2, name)
            e.apply()
        } catch (e: Exception) {
            if (local) return
            val n = fails + 1
            prefs.edit().putInt("fails_$id", n).apply()
            if (n == DOWN_AFTER) notify(ctx, ("down$id").hashCode(),
                Lang.t(ctx, "$name não responde", "$name is not responding"),
                Lang.t(ctx, "Os alertas não puderam ser lidos nas duas últimas tentativas (${e.message}).",
                    "Alerts couldn't be read in the last two attempts (${e.message})."), 4, name)
        }
    }

    companion object {
        private const val PREFS = "clei_alerts"
        private const val CHANNEL = "server_alerts"
        private const val JOB_PERIODIC = 4701
        private const val JOB_NOW = 4702
        private const val DOWN_AFTER = 2

        /** A tela do app está aberta (aí a tailnet é dela; o trabalho não desliga). */
        @Volatile var activityAlive = false

        fun rememberStart(c: Context, hostname: String, controlUrl: String) {
            c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putString("hostname", hostname).putString("controlUrl", controlUrl).apply()
        }

        /** Salva a lista de servidores com alertas e agenda (ou cancela) a busca. */
        fun configure(c: Context, json: String) {
            c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("config", json).apply()
            val js = c.getSystemService(JobScheduler::class.java)
            val count = JSONObject(json).optJSONArray("servers")?.length() ?: 0
            if (count == 0) {
                js.cancel(JOB_PERIODIC)
                js.cancel(JOB_NOW)
                return
            }
            val svc = ComponentName(c, AlertsJob::class.java)
            if (js.getPendingJob(JOB_PERIODIC) == null) {
                js.schedule(JobInfo.Builder(JOB_PERIODIC, svc)
                    .setPeriodic(TimeUnit.MINUTES.toMillis(15))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                    .build())
            }
            js.schedule(JobInfo.Builder(JOB_NOW, svc)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setOverrideDeadline(60_000)
                .build())
        }

        fun notify(c: Context, id: Int, title: String, text: String, priority: Int, server: String) {
            val nm = c.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL, Lang.t(c, "Alertas dos servidores", "Server alerts"), NotificationManager.IMPORTANCE_HIGH).apply {
                        description = Lang.t(c, "Disco cheio, container parado, servidor fora do ar...", "Full disk, stopped container, server down...")
                    })
            }
            val open = PendingIntent.getActivity(
                c, 0, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, CHANNEL) else
                @Suppress("DEPRECATION") Notification.Builder(c)
            b.setSmallIcon(R.drawable.ic_stat_clei).setColor(0xFF0D9488.toInt())
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setSubText(server)
                .setContentIntent(open)
                .setAutoCancel(true)
            try {
                nm.notify(id, b.build())
            } catch (_: SecurityException) {
            }
        }
    }
}
