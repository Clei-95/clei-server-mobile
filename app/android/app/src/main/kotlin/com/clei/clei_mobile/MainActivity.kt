package com.clei.clei_mobile

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity é exigida pelo local_auth (biometria).
class MainActivity : FlutterFragmentActivity() {
    private var windowChannel: MethodChannel? = null
    @Volatile private var volumeKeys = false

    /** Com o terminal aberto, os botões de volume viram teclas (Ctrl, Esc...). */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (volumeKeys && (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                windowChannel?.invokeMethod("volumeKey", if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) "up" else "down")
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AlertsWorker.activityAlive = true
        CoreBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        // "clei/window": liga/desliga o bloqueio de prints e da prévia em
        // apps recentes (FLAG_SECURE), conforme a opção nas Configurações.
        windowChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "clei/window")
        windowChannel!!.setMethodCallHandler { call, result ->
                if (call.method == "setSecure") {
                    val on = call.argument<Boolean>("on") ?: false
                    runOnUiThread {
                        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    result.success(null)
                } else if (call.method == "setLanguage") {
                    Lang.set(applicationContext, call.argument<String>("lang") ?: "pt")
                    result.success(null)
                } else if (call.method == "terminalService") {
                    TerminalService.update(applicationContext, call.argument<Int>("count") ?: 0)
                    result.success(null)
                } else if (call.method == "requestNotifications") {
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 42)
                    }
                    result.success(null)
                } else if (call.method == "volumeKeys") {
                    volumeKeys = call.argument<Boolean>("on") ?: false
                    result.success(null)
                } else if (call.method == "storageGranted") {
                    result.success(storageGranted())
                } else if (call.method == "requestStorage") {
                    requestStorage()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun storageGranted(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) Environment.isExternalStorageManager()
        else checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    /** Android 11+: tela "Acesso a todos os arquivos"; antes disso, permissão comum. */
    private fun requestStorage() {
        runOnUiThread {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName")))
                } catch (e: Exception) {
                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                }
            } else {
                requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE), 41)
            }
        }
    }

    override fun onDestroy() {
        AlertsWorker.activityAlive = false
        super.onDestroy()
    }
}
