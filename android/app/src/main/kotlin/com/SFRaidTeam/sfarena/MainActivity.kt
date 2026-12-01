package com.SFRaidTeam.sfarena

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import rikka.shizuku.Shizuku

/**
 * Мост к Shizuku и к доступу ко всем файлам.
 * Канал "sfarena/native":
 *  status            -> {allFiles, shizukuRunning, shizukuGranted}
 *  requestShizuku    -> "granted" | "denied" | "not_running"
 *  openAllFiles      -> открывает настройки "Доступ ко всем файлам"
 *  exec {cmd}        -> String (stdout команды, выполненной через Shizuku от shell)
 *  readBytes {path}  -> ByteArray
 *  writeBytes {path, data} -> Boolean
 */
class MainActivity : FlutterActivity() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val shizukuRequestCode = 4242
    private var pendingShizukuResult: MethodChannel.Result? = null

    private val permissionListener = Shizuku.OnRequestPermissionResultListener { code, grant ->
        if (code == shizukuRequestCode) {
            pendingShizukuResult?.success(
                if (grant == PackageManager.PERMISSION_GRANTED) "granted" else "denied"
            )
            pendingShizukuResult = null
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Shizuku.addRequestPermissionResultListener(permissionListener)
    }

    override fun onDestroy() {
        Shizuku.removeRequestPermissionResultListener(permissionListener)
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sfarena/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(
                        mapOf(
                            "allFiles" to hasAllFiles(),
                            "shizukuRunning" to shizukuRunning(),
                            "shizukuGranted" to shizukuGranted()
                        )
                    )
                    "requestShizuku" -> requestShizuku(result)
                    "openAllFiles" -> {
                        openAllFilesSettings()
                        result.success(null)
                    }
                    "exec" -> background(result) {
                        execText(call.argument<String>("cmd") ?: "")
                    }
                    "readBytes" -> background(result) {
                        readBytes(call.argument<String>("path") ?: "")
                    }
                    "writeBytes" -> background(result) {
                        writeBytes(
                            call.argument<String>("path") ?: "",
                            call.argument<ByteArray>("data") ?: ByteArray(0)
                        )
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Выполняет блок в фоне и возвращает результат в главный поток. */
    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        Thread {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Throwable) {
                mainHandler.post { result.error("NATIVE", e.message, null) }
            }
        }.start()
    }

    private fun hasAllFiles(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()

    private fun shizukuRunning(): Boolean =
        try {
            Shizuku.pingBinder()
        } catch (e: Throwable) {
            false
        }

    private fun shizukuGranted(): Boolean =
        try {
            Shizuku.pingBinder() &&
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        } catch (e: Throwable) {
            false
        }

    private fun requestShizuku(result: MethodChannel.Result) {
        if (!shizukuRunning()) {
            result.success("not_running")
            return
        }
        if (shizukuGranted()) {
            result.success("granted")
            return
        }
        pendingShizukuResult?.success("denied")
        pendingShizukuResult = result
        try {
            Shizuku.requestPermission(shizukuRequestCode)
        } catch (e: Throwable) {
            pendingShizukuResult = null
            result.success("denied")
        }
    }

    private fun openAllFilesSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val intent = Intent(
            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.parse("package:$packageName")
        )
        startActivity(intent)
    }

    /**
     * Shizuku не публикует newProcess в публичном API (в 13.x он приватный),
     * поэтому вызываем его рефлексией. Работает, пока Shizuku выдал разрешение.
     */
    private fun newShizukuProcess(cmd: String): Process {
        val method = Shizuku::class.java.getDeclaredMethod(
            "newProcess",
            Array<String>::class.java,
            Array<String>::class.java,
            String::class.java
        )
        method.isAccessible = true
        return method.invoke(null, arrayOf("sh", "-c", cmd), null, null) as Process
    }

    private fun shq(s: String): String = "'" + s.replace("'", "'\\''") + "'"

    private fun execText(cmd: String): String {
        val p = newShizukuProcess(cmd)
        val out = p.inputStream.bufferedReader().use { it.readText() }
        p.waitFor()
        return out
    }

    private fun readBytes(path: String): ByteArray {
        val p = newShizukuProcess("cat ${shq(path)} 2>/dev/null")
        val bytes = p.inputStream.use { it.readBytes() }
        p.waitFor()
        return bytes
    }

    private fun writeBytes(path: String, data: ByteArray): Boolean {
        val p = newShizukuProcess("cat > ${shq(path)} 2>/dev/null")
        p.outputStream.use { it.write(data) }
        return p.waitFor() == 0
    }
}
