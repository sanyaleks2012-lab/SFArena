package com.SFRaidTeam.sfarena

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import rikka.shizuku.Shizuku

/**
 * Нативный мост: доступ к файлам через shell Shizuku и статус.
 * Запрос разрешения Shizuku делает Dart-часть (shizuku_permission.dart через пакет shizuku_api).
 *
 * Канал "sfarena/native":
 *  status                  -> {allFiles, shizukuRunning, shizukuGranted}
 *  openAllFiles            -> настройки "Доступ ко всем файлам"
 *  exec {cmd}              -> String (stdout команды)
 *  readBytes {path}        -> ByteArray
 *  writeBytes {path, data} -> Boolean
 */
class MainActivity : FlutterActivity() {

    private val mainHandler = Handler(Looper.getMainLooper())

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

    private fun openAllFilesSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val intent = Intent(
            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.parse("package:$packageName")
        )
        startActivity(intent)
    }

    /**
     * newProcess в Shizuku API приватный (в 13.x), поэтому вызываем его рефлексией.
     * Работает только при выданном разрешении Shizuku.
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
