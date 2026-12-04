package com.clei.clei_mobile

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import java.security.MessageDigest

/**
 * Atualização do próprio app a partir de um APK baixado do servidor.
 *
 * Antes de instalar confere se o APK é deste app e se foi assinado com a
 * mesma chave (um APK trocado no servidor é recusado aqui, antes do Android).
 */
object Updater {

    private fun sha256(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }

    /** Certificados (sha256) com que o pacote foi assinado, incluindo o histórico de rotação. */
    private fun signers(info: PackageInfo): Set<String> {
        val si = info.signingInfo ?: return emptySet()
        val list = if (si.hasMultipleSigners()) si.apkContentsSigners else si.signingCertificateHistory
        return list.map { sha256(it.toByteArray()) }.toSet()
    }

    /** {package, versionName, versionCode, sameSigner} do APK em [path]. */
    fun inspect(c: Context, path: String): Map<String, Any?> {
        val pm = c.packageManager
        val flags = PackageManager.GET_SIGNING_CERTIFICATES
        val apk = pm.getPackageArchiveInfo(path, flags) ?: throw IllegalStateException(Lang.t(c, "O arquivo não é um APK válido", "The file is not a valid APK"))
        val mine = pm.getPackageInfo(c.packageName, flags)
        val apkSigners = signers(apk)
        val mySigners = signers(mine)
        // A chave atual deste app (última da rotação) precisa estar no APK novo.
        val myCurrent = mine.signingInfo?.let {
            if (it.hasMultipleSigners()) it.apkContentsSigners.map { s -> sha256(s.toByteArray()) }
            else listOfNotNull(it.signingCertificateHistory.lastOrNull()?.let { s -> sha256(s.toByteArray()) })
        } ?: emptyList()
        val same = apk.packageName == c.packageName && myCurrent.isNotEmpty() && myCurrent.all { it in apkSigners }
        return mapOf(
            "package" to apk.packageName,
            "versionName" to apk.versionName,
            "versionCode" to apk.longVersionCode,
            "currentCode" to mine.longVersionCode,
            "sameSigner" to same,
            "knownSigner" to apkSigners.any { it in mySigners },
        )
    }

    fun fileSha256(path: String): String {
        val md = MessageDigest.getInstance("SHA-256")
        File(path).inputStream().use { ins ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = ins.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    fun canInstall(c: Context) = c.packageManager.canRequestPackageInstalls()

    fun openInstallSettings(c: Context) {
        c.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${c.packageName}"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Instala pelo PackageInstaller; o Android mostra a confirmação (ou não, se já for o instalador). */
    fun install(c: Context, path: String) {
        val f = File(path)
        val pi = c.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(c.packageName)
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = pi.createSession(params)
        pi.openSession(id).use { s ->
            s.openWrite("app.apk", 0, f.length()).use { out ->
                f.inputStream().use { it.copyTo(out) }
                s.fsync(out)
            }
            val intent = Intent(c, InstallResultReceiver::class.java)
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            s.commit(PendingIntent.getBroadcast(c, id, intent, flags).intentSender)
        }
    }
}

class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        when (val st = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, -999)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = if (Build.VERSION.SDK_INT >= 33)
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                else intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                confirm?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)?.let { c.startActivity(it) }
            }
            PackageInstaller.STATUS_SUCCESS -> Diagnostics.log("atualização: instalada")
            else -> {
                val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "status $st"
                Diagnostics.log("atualização: falhou ($msg)")
                TaskNotifier.show(c, 9901, Lang.t(c, "Atualização não instalada", "Update not installed"), msg, 0, true, true)
            }
        }
    }
}
