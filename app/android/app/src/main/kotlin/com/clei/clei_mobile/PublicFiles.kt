package com.clei.clei_mobile

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File

/** Salva arquivos na pasta Downloads pública do Android (Downloads/CleiServer). */
object PublicFiles {
    private const val SUBDIR = "CleiServer"

    fun mimeOf(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    /**
     * Copia [src] para Downloads/CleiServer/[name] e apaga o temporário.
     * Devolve a URI content:// do arquivo salvo.
     */
    fun saveToDownloads(c: Context, src: File, name: String): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            // Android 9 ou anterior: grava direto na pasta (sem MediaStore.Downloads).
            @Suppress("DEPRECATION")
            val dir = File(android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_DOWNLOADS), SUBDIR).apply { mkdirs() }
            val dst = File(dir, name)
            src.copyTo(dst, overwrite = true)
            src.delete()
            return Uri.fromFile(dst).toString()
        }
        val resolver = c.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mimeOf(name))
            put(MediaStore.Downloads.RELATIVE_PATH, "Download/$SUBDIR")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("não foi possível criar o arquivo em Downloads")
        try {
            resolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        } finally {
            src.delete()
        }
        return uri.toString()
    }

    /** Abre o arquivo com o app padrão do Android. */
    fun open(c: Context, uriStr: String, name: String) {
        val uri = Uri.parse(uriStr)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, c.contentResolver.getType(uri) ?: mimeOf(name))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        c.startActivity(Intent.createChooser(intent, Lang.t(c, "Abrir com", "Open with")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun uriFor(c: Context, f: File): Uri =
        FileProvider.getUriForFile(c, c.packageName + ".files", f)

    /** Abre um arquivo local (cache ou armazenamento) com o app padrão. */
    fun openLocal(c: Context, f: File) {
        val uri = uriFor(c, f)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeOf(f.name))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        c.startActivity(Intent.createChooser(intent, Lang.t(c, "Abrir com", "Open with")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Compartilha arquivos (e-mail, WhatsApp, Bluetooth...). */
    fun share(c: Context, files: List<File>) {
        if (files.isEmpty()) return
        val uris = ArrayList(files.map { uriFor(c, it) })
        val mimes = files.map { mimeOf(it.name) }.distinct()
        val intent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).apply { putExtra(Intent.EXTRA_STREAM, uris[0]) }
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).apply { putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris) }
        }
        intent.type = if (mimes.size == 1) mimes[0] else "*/*"
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        c.startActivity(Intent.createChooser(intent, "Compartilhar").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    fun md5(f: File): String {
        val md = java.security.MessageDigest.getInstance("MD5")
        f.inputStream().use { input ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}
