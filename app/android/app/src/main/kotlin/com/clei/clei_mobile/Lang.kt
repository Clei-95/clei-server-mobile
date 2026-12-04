package com.clei.clei_mobile

import android.content.Context
import java.util.Locale

/**
 * Idioma dos textos do lado Android (notificações). O Flutter informa o idioma
 * em uso (automático ou escolhido nas Configurações) e ele fica salvo para o
 * job de alertas, que roda sem o Flutter.
 */
object Lang {
    private const val PREFS = "clei_lang"

    fun set(c: Context, lang: String) {
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("lang", lang).apply()
    }

    fun isPt(c: Context): Boolean {
        val l = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("lang", null)
            ?: Locale.getDefault().language
        return l == "pt"
    }

    /** Escolhe o texto em português ou inglês. */
    fun t(c: Context, pt: String, en: String) = if (isPt(c)) pt else en
}
