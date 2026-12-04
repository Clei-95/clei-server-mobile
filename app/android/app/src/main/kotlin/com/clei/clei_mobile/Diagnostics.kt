package com.clei.clei_mobile

import android.content.Context
import android.os.Build
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale

/**
 * Diagnóstico local: guarda crashes do Kotlin e do Go em arquivos privados do
 * app e mantém as últimas linhas de log em memória. Nada sai do aparelho.
 */
object Diagnostics {
    private const val MAX_LINES = 400
    private val lines = ArrayDeque<String>()
    private val fmt = SimpleDateFormat("HH:mm:ss", Locale.US)
    @Volatile private var logFile: File? = null

    fun goCrashFile(c: Context) = File(c.filesDir, "go-crash.log")
    private fun ktCrashFile(c: Context) = File(c.filesDir, "kotlin-crash.log")
    private fun sessionLog(c: Context) = File(c.filesDir, "last-session.log")

    fun install(c: Context) {
        // Guarda o log da sessão anterior (útil quando o app fechou sozinho).
        val cur = File(c.filesDir, "session.log")
        if (cur.exists()) cur.renameTo(sessionLog(c))
        logFile = cur

        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            try {
                val sw = StringWriter()
                e.printStackTrace(PrintWriter(sw))
                ktCrashFile(c).appendText("=== ${Date()} thread=${t.name}\n$sw\n")
            } catch (_: Throwable) {
            }
            prev?.uncaughtException(t, e)
        }
    }

    @Synchronized
    fun log(msg: String) {
        val line = "${fmt.format(Date())} $msg"
        lines.addLast(line)
        while (lines.size > MAX_LINES) lines.removeFirst()
        try {
            logFile?.appendText(line + "\n")
        } catch (_: Throwable) {
        }
    }

    @Synchronized
    fun report(c: Context): String {
        val sb = StringBuilder()
        sb.append("Aparelho: ${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})\n\n")
        for ((title, f) in listOf(
            "CRASH GO" to goCrashFile(c),
            "CRASH KOTLIN" to ktCrashFile(c),
            "LOG DA SESSÃO ANTERIOR" to sessionLog(c),
        )) {
            if (f.exists() && f.length() > 0) {
                sb.append("===== $title =====\n")
                sb.append(f.readText().takeLast(20000)).append("\n\n")
            }
        }
        sb.append("===== LOG ATUAL =====\n")
        lines.forEach { sb.append(it).append('\n') }
        return sb.toString()
    }

    fun hadCrash(c: Context): Boolean =
        goCrashFile(c).let { it.exists() && it.length() > 0 } || ktCrashFile(c).exists()

    @Synchronized
    fun clear(c: Context) {
        goCrashFile(c).writeText("")
        ktCrashFile(c).delete()
        sessionLog(c).delete()
        lines.clear()
    }
}
