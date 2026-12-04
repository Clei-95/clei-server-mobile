package com.clei.clei_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Guarda o estado do nó Tailscale (chaves da máquina/nó) criptografado com
 * AES-256-GCM, com a chave presa no Android Keystore (hardware quando houver).
 * Os arquivos ficam na pasta privada do app.
 */
class SecureState(context: Context) {
    private val dir = File(context.filesDir, "ts-state").apply { mkdirs() }
    private val alias = "clei_ts_state"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    private fun file(k: String): File {
        val name = k.toByteArray().joinToString("") { "%02x".format(it) }
        return File(dir, name)
    }

    @Synchronized
    fun read(k: String): ByteArray {
        val f = file(k)
        if (!f.exists()) return ByteArray(0)
        return try {
            val all = f.readBytes()
            val iv = all.copyOfRange(0, 12)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
            c.doFinal(all, 12, all.size - 12)
        } catch (e: Exception) {
            ByteArray(0)
        }
    }

    @Synchronized
    fun write(k: String, value: ByteArray?) {
        val f = file(k)
        if (value == null || value.isEmpty()) {
            f.delete(); return
        }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val enc = c.doFinal(value)
        val tmp = File(dir, f.name + ".tmp")
        tmp.writeBytes(c.iv + enc)
        tmp.renameTo(f)
    }

    @Synchronized
    fun wipe() {
        dir.listFiles()?.forEach { it.delete() }
    }
}
