package com.clei.clei_mobile

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.util.Base64
import java.nio.ByteBuffer
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.spec.MGF1ParameterSpec
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

/**
 * Cofre das senhas e chaves SSH, preso à biometria / PIN do aparelho.
 *
 * Usa um par RSA no Android Keystore: a chave pública cifra sem pedir nada
 * (o app pode salvar a qualquer momento); a privada só decifra até 60 s
 * depois de a pessoa se autenticar (digital, rosto forte ou PIN). Os dados
 * vão em AES-GCM com uma chave aleatória cifrada pelo RSA.
 */
object Vault {
    private const val ALIAS = "clei_vault_rsa"
    private const val VALIDITY_SECONDS = 60
    private val oaep = OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)

    private fun keystore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun exists(): Boolean = keystore().containsAlias(ALIAS)

    fun create() {
        if (exists()) return
        val b = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(2048)
            .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
            .setUserAuthenticationRequired(true)
            // Cadastrar outra digital não deve apagar o cofre.
            .setInvalidatedByBiometricEnrollment(false)
        if (Build.VERSION.SDK_INT >= 30) {
            b.setUserAuthenticationParameters(VALIDITY_SECONDS,
                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
        } else {
            @Suppress("DEPRECATION")
            b.setUserAuthenticationValidityDurationSeconds(VALIDITY_SECONDS)
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, "AndroidKeyStore").apply {
            initialize(b.build())
            generateKeyPair()
        }
    }

    fun delete() {
        val ks = keystore()
        if (ks.containsAlias(ALIAS)) ks.deleteEntry(ALIAS)
    }

    fun encrypt(plain: String): String {
        val ksPub = keystore().getCertificate(ALIAS)?.publicKey ?: throw IllegalStateException("cofre não criado")
        val pub = java.security.KeyFactory.getInstance(ksPub.algorithm)
            .generatePublic(java.security.spec.X509EncodedKeySpec(ksPub.encoded))
        val aes = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        // A chave pública fica fora do Keystore para cifrar sem autenticação.
        val rsa = Cipher.getInstance("RSA/ECB/OAEPPadding").apply { init(Cipher.ENCRYPT_MODE, pub, oaep) }
        val ek = rsa.doFinal(aes)
        val gcm = Cipher.getInstance("AES/GCM/NoPadding")
            .apply { init(Cipher.ENCRYPT_MODE, SecretKeySpec(aes, "AES"), GCMParameterSpec(128, iv)) }
        val ct = gcm.doFinal(plain.toByteArray(Charsets.UTF_8))
        val buf = ByteBuffer.allocate(2 + ek.size + iv.size + ct.size)
            .putShort(ek.size.toShort()).put(ek).put(iv).put(ct)
        return Base64.encodeToString(buf.array(), Base64.NO_WRAP)
    }

    /** Lança [AuthRequired] se a pessoa não se autenticou há pouco. */
    fun decrypt(data: String): String {
        val buf = ByteBuffer.wrap(Base64.decode(data, Base64.NO_WRAP))
        val ek = ByteArray(buf.short.toInt()).also { buf.get(it) }
        val iv = ByteArray(12).also { buf.get(it) }
        val ct = ByteArray(buf.remaining()).also { buf.get(it) }
        val priv = keystore().getKey(ALIAS, null) as? PrivateKey ?: throw IllegalStateException("cofre não encontrado")
        val aes = try {
            Cipher.getInstance("RSA/ECB/OAEPPadding").apply { init(Cipher.DECRYPT_MODE, priv, oaep) }.doFinal(ek)
        } catch (e: UserNotAuthenticatedException) {
            throw AuthRequired()
        } catch (e: java.security.InvalidKeyException) {
            if (e is UserNotAuthenticatedException || e.cause is UserNotAuthenticatedException) throw AuthRequired()
            throw e
        }
        val gcm = Cipher.getInstance("AES/GCM/NoPadding")
            .apply { init(Cipher.DECRYPT_MODE, SecretKeySpec(aes, "AES"), GCMParameterSpec(128, iv)) }
        return String(gcm.doFinal(ct), Charsets.UTF_8)
    }

    class AuthRequired : Exception("AUTH_REQUIRED")
}
