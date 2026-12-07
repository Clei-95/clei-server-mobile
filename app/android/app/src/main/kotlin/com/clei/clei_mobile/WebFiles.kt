package com.clei.clei_mobile

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.MimeTypeMap
import android.webkit.WebView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Downloads e envios das páginas abertas no app.
 *
 * A WebView só avisa que uma página quer baixar algo; quem baixa é o app, com
 * os mesmos cookies da página. Arquivos gerados pela própria página (blob:) só
 * existem dentro dela, então um script os lê em pedaços e entrega por [Bridge].
 */
object WebFiles {
    private val main = Handler(Looper.getMainLooper())
    private val jobs = ConcurrentHashMap<String, BlobJob>()
    private const val BLOB_TIMEOUT_MS = 30_000L
    private const val PROGRESS_MS = 100L

    /** Liga os downloads de [web]. Chamar na thread de UI, antes de carregar a página. */
    fun attach(web: WebView, view: Long, emit: (Map<String, Any?>) -> Unit) {
        web.addJavascriptInterface(Bridge, "CleiDownload")
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web, HOOK_JS, setOf("*"))
        }
        web.setDownloadListener { url, userAgent, disposition, mime, size ->
            val key = if (url.startsWith("data:")) "data:" else url
            val referer = web.url ?: ""
            web.evaluateJavascript("window.__cleiDl ? __cleiDl.name(${JSONObject.quote(key)}) : ''") { r ->
                val hint = try { JSONTokener(r ?: "").nextValue() as? String } catch (_: Exception) { null }
                val ext = mime?.substringBefore(';')?.trim()
                    ?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
                emit(mapOf(
                    "type" to "webDownload", "view" to view, "url" to url, "userAgent" to (userAgent ?: ""),
                    "disposition" to (disposition ?: ""), "mime" to (mime ?: ""), "size" to size,
                    "hint" to (hint ?: ""), "referer" to referer, "ext" to (ext ?: "")))
            }
        }
    }

    /** Baixa [url] para [dst] com os cookies da página. Cada redirecionamento usa só os cookies do próprio endereço. */
    fun download(url: String, userAgent: String, referer: String, mime: String, dst: File, progress: (Long, Long) -> Boolean) {
        var u = URL(url)
        var hops = 0
        try {
            while (true) {
                if (u.protocol != "http" && u.protocol != "https") throw IllegalStateException("WEB_UNSUPPORTED")
                val c = u.openConnection() as HttpURLConnection
                try {
                    c.instanceFollowRedirects = false
                    c.connectTimeout = 20_000
                    c.readTimeout = 60_000
                    c.setRequestProperty("Accept-Encoding", "identity") // para saber o tamanho
                    if (userAgent.isNotEmpty()) c.setRequestProperty("User-Agent", userAgent)
                    // O endereço da página só vai para o próprio site.
                    if (sameOrigin(referer, u)) c.setRequestProperty("Referer", referer)
                    CookieManager.getInstance().getCookie(u.toString())?.let { c.setRequestProperty("Cookie", it) }
                    val code = c.responseCode
                    if (code in setOf(301, 302, 303, 307, 308)) {
                        val to = c.getHeaderField("Location")
                        if (to == null || ++hops > 10) throw IllegalStateException("WEB_HTTP $code")
                        u = URL(u, to)
                        continue
                    }
                    if (code !in 200..299) throw IllegalStateException("WEB_HTTP $code")
                    // Pedimos um arquivo e veio uma página: sessão vencida ou download que só funciona por formulário.
                    if ((c.contentType ?: "").startsWith("text/html") && !mime.startsWith("text/html") &&
                        c.getHeaderField("Content-Disposition") == null) throw IllegalStateException("WEB_HTML")
                    save(c, dst, progress)
                    return
                } finally {
                    c.disconnect()
                }
            }
        } catch (e: Exception) {
            dst.delete()
            throw e
        }
    }

    private fun save(c: HttpURLConnection, dst: File, progress: (Long, Long) -> Boolean) {
        val total = c.contentLengthLong
        var done = 0L
        var last = 0L
        dst.outputStream().use { out ->
            c.inputStream.use { input ->
                val buf = ByteArray(1 shl 16)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    out.write(buf, 0, n)
                    done += n
                    val now = System.currentTimeMillis()
                    if (now - last >= PROGRESS_MS) {
                        last = now
                        if (!progress(done, total)) throw IllegalStateException("WEB_CANCELLED")
                    }
                }
            }
        }
        if (total >= 0 && done != total) throw IllegalStateException("WEB_INCOMPLETE")
        if (!progress(done, done)) throw IllegalStateException("WEB_CANCELLED")
    }

    private fun sameOrigin(a: String, b: URL): Boolean = try {
        val x = URL(a)
        x.protocol == b.protocol && x.host == b.host && x.port == b.port
    } catch (_: Exception) {
        false
    }

    /** Lê um blob: de dentro da página para [dst]. Bloqueia até terminar. */
    fun downloadBlob(web: WebView, url: String, dst: File, progress: (Long, Long) -> Boolean) {
        val token = UUID.randomUUID().toString()
        val job = BlobJob(dst.outputStream(), progress)
        jobs[token] = job
        try {
            main.post {
                try {
                    web.evaluateJavascript("($READ_JS)(${JSONObject.quote(url)}, ${JSONObject.quote(token)})", null)
                } catch (e: Exception) {
                    job.finish("WEB_GONE")
                }
            }
            while (!job.finished.await(500, TimeUnit.MILLISECONDS)) {
                // Sem notícias da página: foi fechada ou trocada no meio.
                if (System.currentTimeMillis() - job.lastAt > BLOB_TIMEOUT_MS) job.finish("WEB_GONE")
            }
            job.error?.let { throw IllegalStateException(it) }
        } catch (e: Exception) {
            dst.delete()
            throw e
        } finally {
            jobs.remove(token)
            job.close()
        }
    }

    private class BlobJob(private val out: OutputStream, private val progress: (Long, Long) -> Boolean) {
        val finished = CountDownLatch(1)
        @Volatile var lastAt = System.currentTimeMillis()
        @Volatile var error: String? = null
        private var done = 0L

        @Synchronized fun chunk(data: ByteArray, total: Long): Boolean {
            if (finished.count == 0L) return false
            out.write(data)
            done += data.size
            lastAt = System.currentTimeMillis()
            if (!progress(done, total)) finish("WEB_CANCELLED")
            return finished.count > 0L
        }

        @Synchronized fun finish(err: String?) {
            if (finished.count == 0L) return
            error = err
            finished.countDown()
        }

        @Synchronized fun close() = out.close()
    }

    /** Visível para as páginas, mas só aceita dados com o código sorteado para cada download. */
    object Bridge {
        @JavascriptInterface
        fun chunk(token: String?, base64: String?, total: Double): Boolean {
            val job = jobs[token ?: return false] ?: return false
            return try {
                job.chunk(Base64.decode(base64 ?: "", Base64.DEFAULT), total.toLong())
            } catch (e: Exception) {
                job.finish(e.message ?: e.toString())
                false
            }
        }

        @JavascriptInterface
        fun end(token: String?, error: String?) {
            jobs[token ?: return]?.finish(if (error.isNullOrEmpty()) null else "WEB_BLOB $error")
        }
    }

    /** Seletor de arquivos do Android para os tipos aceitos pela página (image/png, .pdf...). */
    fun pickIntent(accept: List<String>, multiple: Boolean): Intent {
        val mimes = accept.flatMap { it.split(',') }.map { it.trim().lowercase() }.filter { it.isNotEmpty() }.map {
            if (it.startsWith(".")) MimeTypeMap.getSingleton().getMimeTypeFromExtension(it.substring(1))
            else it.takeIf { m -> '/' in m }
        }
        // Extensão que o Android não conhece: mostra tudo, para não esconder o arquivo certo.
        val known = if (mimes.any { it == null }) emptyList() else mimes.filterNotNull().distinct()
        return Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = known.singleOrNull() ?: "*/*"
            if (known.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, known.toTypedArray())
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        }
    }

    fun pickedUris(data: Intent?): List<String> {
        val clip = data?.clipData
        val uris: List<Uri?> =
            if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOf(data?.data)
        // Só arquivos entregues pelo seletor, nunca um caminho (file://) do próprio app.
        return uris.filterNotNull().filter { it.scheme == "content" }.map { it.toString() }
    }

    /**
     * Roda antes dos scripts da página: guarda os blobs (muitas páginas os
     * descartam logo após o clique) e o nome sugerido em a[download].
     */
    private const val HOOK_JS = """(function () {
  if (window.__cleiDl) return;
  var blobs = {}, last = null;
  Object.defineProperty(window, '__cleiDl', { value: {
    blob: function (u) { return blobs[u]; },
    name: function (u) {
      if (!last) return '';
      return last[0] === u || (u === 'data:' && last[0].indexOf('data:') === 0) ? last[1] : '';
    }
  } });
  var make = URL.createObjectURL, revoke = URL.revokeObjectURL;
  URL.createObjectURL = function (o) {
    var u = make.apply(URL, arguments);
    if (o instanceof Blob) blobs[u] = o;
    return u;
  };
  URL.revokeObjectURL = function (u) {
    setTimeout(function () { delete blobs[u]; }, 60000);
    return revoke.apply(URL, arguments);
  };
  function note(a) { if (a && a.hasAttribute('download')) last = [a.href, a.download]; }
  document.addEventListener('click', function (e) {
    var t = e.target;
    note(t && t.closest && t.closest('a[download]'));
  }, true);
  var click = HTMLElement.prototype.click, dispatch = EventTarget.prototype.dispatchEvent;
  HTMLAnchorElement.prototype.click = function () { note(this); return click.apply(this, arguments); };
  HTMLAnchorElement.prototype.dispatchEvent = function (e) {
    if (e && e.type === 'click') note(this);
    return dispatch.apply(this, arguments);
  };
})();"""

    private const val READ_JS = """async function (url, token) {
  try {
    var b = window.__cleiDl && __cleiDl.blob(url);
    if (!b) b = await (await fetch(url)).blob();
    var size = 1 << 20;
    for (var i = 0; i < b.size; i += size) {
      var data = await new Promise(function (ok, fail) {
        var r = new FileReader();
        r.onload = function () { ok(r.result); };
        r.onerror = function () { fail(r.error); };
        r.readAsDataURL(b.slice(i, i + size));
      });
      if (!CleiDownload.chunk(token, data.slice(data.indexOf(',') + 1), b.size)) return;
    }
    CleiDownload.end(token, '');
  } catch (e) { CleiDownload.end(token, String(e)); }
}"""
}
