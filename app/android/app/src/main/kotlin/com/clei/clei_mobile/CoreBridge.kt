package com.clei.clei_mobile

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.clei.core.Core
import com.clei.core.Platform
import com.clei.core.ProgressSink
import com.clei.core.TerminalSink
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Ponte Flutter <-> núcleo Go.
 *  - MethodChannel "clei/core": chamadas (rodam fora da thread de UI)
 *  - EventChannel  "clei/events": saída do terminal, progresso de arquivos, fechamentos
 */
class CoreBridge(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private val pool = Executors.newCachedThreadPool()
    private val openLock = Any()
    private var events: EventChannel.EventSink? = null
    private val state = SecureState(context)

    init {
        MethodChannel(messenger, "clei/core").setMethodCallHandler(this)
        EventChannel(messenger, "clei/events").setStreamHandler(this)
        ensureCore(context)
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) { events = sink }
    override fun onCancel(arguments: Any?) { events = null }

    fun emit(ev: Map<String, Any?>) = main.post { events?.success(ev) }

    fun <T> run(result: MethodChannel.Result, block: () -> T) {
        pool.execute {
            try {
                val v = block()
                main.post { result.success(if (v == Unit) null else v) }
            } catch (e: Exception) {
                Diagnostics.log("erro: ${e.message ?: e}")
                main.post { result.error("core", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun MethodCall.s(k: String) = argument<String>(k) ?: ""
    private fun MethodCall.l(k: String) = (argument<Number>(k) ?: 0).toLong()
    private fun MethodCall.b(k: String) = argument<Boolean>(k) ?: false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method !in setOf("status", "ping", "pingMs", "via", "sshWrite", "sshResize", "diagnostics", "dockerStats", "dockerLogs", "sftpExec")) {
            Diagnostics.log("chamada: ${call.method}")
        }
        when (call.method) {
            "start" -> run(result) {
                AlertsWorker.rememberStart(context, call.s("hostname"), call.s("controlUrl"))
                Core.start(context.filesDir.resolve("tsnet").absolutePath,
                    call.s("hostname"), call.s("authKey"), call.s("controlUrl"))
            }
            "stop" -> run(result) { Core.stop() }
            "diagnostics" -> run(result) { Diagnostics.report(context) }
            "clearDiagnostics" -> run(result) { Diagnostics.clear(context) }
            "hadCrash" -> run(result) { Diagnostics.hadCrash(context) }
            "peers" -> run(result) { Core.peers() }
            "tempDownloadPath" -> run(result) {
                val dir = context.cacheDir.resolve("downloads").apply { mkdirs() }
                dir.resolve(System.nanoTime().toString()).absolutePath
            }
            "saveToDownloads" -> run(result) {
                PublicFiles.saveToDownloads(context, java.io.File(call.s("path")), call.s("name"))
            }
            "webDownload" -> run(result) {
                WebFiles.download(call.s("url"), call.s("userAgent"), call.s("referer"), call.s("mime"),
                    java.io.File(call.s("path")), report(call.s("transfer")))
            }
            "openFile" -> run(result) { PublicFiles.open(context, call.s("uri"), call.s("name")) }
            "status" -> run(result) { Core.status() }
            "logout" -> run(result) { try { Core.logout() } finally { state.wipe() } }

            "startWebProxy" -> run(result) { Core.startWebProxy(call.s("target"), call.b("insecure")) }
            "stopWebProxy" -> run(result) { Core.stopWebProxy(call.s("url")) }
            "httpRequest" -> run(result) {
                Core.httpRequest(call.s("method"), call.s("url"), call.s("headers"), call.s("body"), call.b("insecure"))
            }
            "ping" -> run(result) { Core.ping(call.s("host"), call.l("port")) }
            "pingMs" -> run(result) { Core.pingMs(call.s("host"), call.l("port"), call.l("timeout")) }
            "via" -> run(result) { Core.via(call.s("host")) }
            "setLocalHosts" -> run(result) { Core.setLocalHosts(call.s("hosts")); null }
            "scanLan" -> run(result) { Core.scanLAN(call.l("port"), call.l("timeout")) }

            "sshOpen" -> run(result) {
                synchronized(openLock) {
                    val sink = TermSink()
                    val id = Core.sshOpen(call.s("host"), call.l("port"), call.s("user"), call.s("key"),
                        call.s("password"), call.s("fingerprint"), call.s("command"), call.l("cols"), call.l("rows"), sink)
                    sink.setId(id)
                    mapOf("id" to id, "fingerprint" to Core.lastHostFingerprint())
                }
            }
            "sshWrite" -> run(result) { Core.sshWrite(call.l("id"), call.argument<ByteArray>("data") ?: ByteArray(0)) }
            "sshResize" -> run(result) { Core.sshResize(call.l("id"), call.l("cols"), call.l("rows")) }
            "sshClose" -> run(result) { Core.sshClose(call.l("id")) }

            "sftpOpen" -> run(result) {
                synchronized(openLock) {
                    val id = Core.sftpOpen(call.s("host"), call.l("port"), call.s("user"), call.s("key"),
                        call.s("password"), call.s("fingerprint"))
                    mapOf("id" to id, "fingerprint" to Core.lastHostFingerprint())
                }
            }
            "sftpHome" -> run(result) { Core.sftpHome(call.l("id")) }
            "sftpList" -> run(result) { Core.sftpList(call.l("id"), call.s("path")) }
            "sftpDownload" -> run(result) {
                Core.sftpDownload(call.l("id"), call.s("remote"), call.s("local"), progress(call.s("transfer")))
            }
            "sftpUpload" -> run(result) {
                Core.sftpUpload(call.l("id"), call.s("local"), call.s("remote"), progress(call.s("transfer")))
            }
            "httpGet" -> run(result) { Core.httpGet(call.s("url"), call.l("timeout").let { if (it <= 0) 15L else it }) }
            "alertsConfig" -> run(result) { AlertsWorker.configure(context, call.s("json")) }
            "updateInspect" -> run(result) { Updater.inspect(context, call.s("path")) }
            "updateSha256" -> run(result) { Updater.fileSha256(call.s("path")) }
            "updateCanInstall" -> run(result) { Updater.canInstall(context) }
            "updateOpenSettings" -> run(result) { Updater.openInstallSettings(context) }
            "updateInstall" -> run(result) { Updater.install(context, call.s("path")) }
            "vaultExists" -> run(result) { Vault.exists() }
            "vaultCreate" -> run(result) { Vault.create() }
            "vaultDelete" -> run(result) { Vault.delete() }
            "vaultEncrypt" -> run(result) { Vault.encrypt(call.s("data")) }
            "vaultDecrypt" -> run(result) { Vault.decrypt(call.s("data")) }
            "cancelTransfer" -> { cancelled.add(call.s("transfer")); result.success(null) }
            "taskNotify" -> {
                TaskNotifier.show(context, call.l("id").toInt(), call.s("title"), call.s("text"),
                    call.l("percent").toInt(), call.argument<Boolean>("done") ?: false,
                    call.argument<Boolean>("error") ?: false)
                result.success(null)
            }
            "sftpMkdir" -> run(result) { Core.sftpMkdir(call.l("id"), call.s("path")) }
            "sftpRemove" -> run(result) { Core.sftpRemove(call.l("id"), call.s("path")) }
            "sftpRename" -> run(result) { Core.sftpRename(call.l("id"), call.s("from"), call.s("to")) }
            "sftpClose" -> run(result) { Core.sftpClose(call.l("id")) }
            "sftpReadFile" -> run(result) { Core.sftpReadFile(call.l("id"), call.s("path"), call.l("max")) }
            "sftpExec" -> run(result) { Core.sftpExec(call.l("id"), call.s("cmd")) }
            "forwardStart" -> run(result) {
                Core.forwardStart(call.l("id"), call.s("host"), call.l("port"), call.l("localPort"))
            }
            "forwardTest" -> run(result) { Core.forwardTest(call.l("id"), call.s("host"), call.l("port")) }
            "forwardStop" -> run(result) { Core.forwardStop(call.l("port")) }
            "sftpMove" -> run(result) { Core.sftpMove(call.l("id"), call.s("from"), call.s("to")) }

            "dockerRequest" -> run(result) {
                Core.dockerRequest(call.l("id"), call.s("method"), call.s("path"), call.s("body"))
            }
            "dockerLogs" -> run(result) {
                Core.dockerLogs(call.l("id"), call.s("container"), call.l("tail"), call.l("since"))
            }
            "dockerStats" -> run(result) { Core.dockerStats(call.l("id"), call.s("ids")) }

            "backupEncrypt" -> run(result) { Core.backupEncrypt(call.s("data"), call.s("password")) }
            "backupDecrypt" -> run(result) { Core.backupDecrypt(call.s("data"), call.s("password")) }

            "generateSshKey" -> run(result) { Core.generateSSHKey(call.s("comment")) }

            "cacheFilePath" -> run(result) {
                val dir = context.cacheDir.resolve("share").resolve(System.nanoTime().toString()).apply { mkdirs() }
                dir.resolve(call.s("name").replace('/', '_')).absolutePath
            }
            "openLocal" -> run(result) { PublicFiles.openLocal(context, java.io.File(call.s("path"))) }
            "shareFiles" -> run(result) {
                PublicFiles.share(context, (call.argument<List<String>>("paths") ?: emptyList()).map { java.io.File(it) })
            }
            "md5" -> run(result) { PublicFiles.md5(java.io.File(call.s("path"))) }
            "freeSpace" -> run(result) {
                val st = android.os.StatFs(call.s("path"))
                listOf(st.availableBytes, st.totalBytes)
            }

            else -> result.notImplemented()
        }
    }

    private val cancelled = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()

    private fun progress(transfer: String) = object : ProgressSink {
        override fun onProgress(done: Long, total: Long): Boolean {
            emit(mapOf("type" to "progress", "transfer" to transfer, "done" to done, "total" to total))
            return !cancelled.contains(transfer)
        }
    }

    fun report(transfer: String): (Long, Long) -> Boolean = progress(transfer)::onProgress

    /** Recebe a saída do shell; segura os eventos até o id da sessão ser conhecido. */
    private inner class TermSink : TerminalSink {
        private val ready = java.util.concurrent.CountDownLatch(1)
        @Volatile private var id = 0L
        fun setId(v: Long) { id = v; ready.countDown() }
        override fun onData(data: ByteArray?) {
            ready.await()
            emit(mapOf("type" to "term", "id" to id, "data" to data))
        }
        override fun onClosed(reason: String?) {
            ready.await(2, java.util.concurrent.TimeUnit.SECONDS)
            emit(mapOf("type" to "termClosed", "id" to id, "reason" to reason))
        }
    }

    companion object {
        @Volatile private var initialized = false

        /** Liga o núcleo Go uma vez por processo (app ou trabalho em segundo plano). */
        @Synchronized
        fun ensureCore(context: Context) {
            if (initialized) return
            val state = SecureState(context)
            Diagnostics.install(context)
            Diagnostics.log("núcleo: iniciando processo")
            try {
                Core.init(object : Platform {
                    override fun getInterfaces(): String = NetInfo.interfacesJson()
                    override fun stateRead(key: String): ByteArray = state.read(key)
                    override fun stateWrite(key: String, value: ByteArray?) = state.write(key, value)
                    override fun log(msg: String) {
                        Log.i("CleiCore", msg)
                        Diagnostics.log(msg)
                    }
                }, Diagnostics.goCrashFile(context).absolutePath)
                NetInfo.watchDefaultRoute(context) { Core.setDefaultRouteInterface(it) }
                Diagnostics.log("núcleo Go iniciado")
            } catch (t: Throwable) {
                Diagnostics.log("ERRO ao iniciar núcleo: $t")
            }
            initialized = true
        }
    }
}
