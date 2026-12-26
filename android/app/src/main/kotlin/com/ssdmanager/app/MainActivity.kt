package com.ssdmanager.app

import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var storageReceiver: BroadcastReceiver? = null
    private var usbDrives: UsbDriveChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        usbDrives = UsbDriveChannel(applicationContext, messenger)
        // Debug builds only: adb shell am start -n <pkg>/.MainActivity --es ntfs_selftest <image>
        val img = intent?.getStringExtra("ntfs_selftest")
        intent?.removeExtra("ntfs_selftest")
        if (img != null && (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            usbDrives?.selfTest(img)
        }

        MethodChannel(messenger, "ssd_manager/storage").setMethodCallHandler { call, result ->
            when (call.method) {
                "getVolumes" -> {
                    try {
                        result.success(getVolumes())
                    } catch (e: Exception) {
                        result.error("VOLUMES", e.message, null)
                    }
                }
                "openFile" -> {
                    val path = call.argument<String>("path")
                    val mime = call.argument<String>("mime") ?: "*/*"
                    result.success(if (path == null) "error" else openFile(File(path), mime))
                }
                "scanFiles" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    MediaScannerConnection.scanFile(this, paths.toTypedArray(), null, null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Fires whenever a USB drive / SD card is attached, mounted, ejected...
        EventChannel(messenger, "ssd_manager/storage_events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    val receiver = object : BroadcastReceiver() {
                        override fun onReceive(context: Context, intent: Intent) {
                            events.success(intent.action ?: "changed")
                        }
                    }
                    val filter = IntentFilter().apply {
                        addAction(Intent.ACTION_MEDIA_MOUNTED)
                        addAction(Intent.ACTION_MEDIA_UNMOUNTED)
                        addAction(Intent.ACTION_MEDIA_REMOVED)
                        addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
                        addAction(Intent.ACTION_MEDIA_EJECT)
                        addAction(Intent.ACTION_MEDIA_UNMOUNTABLE)
                        addAction(Intent.ACTION_MEDIA_CHECKING)
                        addDataScheme("file")
                    }
                    if (Build.VERSION.SDK_INT >= 33) {
                        registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                    } else {
                        registerReceiver(receiver, filter)
                    }
                    storageReceiver = receiver
                }

                override fun onCancel(arguments: Any?) {
                    storageReceiver?.let { runCatching { unregisterReceiver(it) } }
                    storageReceiver = null
                }
            }
        )
    }

    override fun onDestroy() {
        usbDrives?.dispose()
        usbDrives = null
        storageReceiver?.let { runCatching { unregisterReceiver(it) } }
        storageReceiver = null
        super.onDestroy()
    }

    /** Directory of a volume; null while it is not mounted. */
    private fun volumeDir(v: StorageVolume): File? {
        if (Build.VERSION.SDK_INT >= 30) return v.directory
        return try {
            v.javaClass.getMethod("getPathFile").invoke(v) as? File
        } catch (e: Exception) {
            null
        }
    }

    /** Best-effort "is this a USB drive (not an SD card)" check. */
    private fun isUsb(v: StorageVolume, desc: String): Boolean {
        if (!v.isRemovable) return false
        val d = desc.lowercase()
        return d.contains("usb") || d.contains("otg") || !d.contains("sd")
    }

    /** Opens [file] in another app through this app's FileProvider. */
    private fun openFile(file: File, mime: String): String {
        if (!file.exists()) return "missing"
        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
            val view = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(view, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            "done"
        } catch (e: ActivityNotFoundException) {
            "noApp"
        } catch (e: Exception) {
            "error"
        }
    }

    private fun getVolumes(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val seen = HashSet<String>()
        val sm = getSystemService(Context.STORAGE_SERVICE) as StorageManager

        for (v in sm.storageVolumes) {
            val desc = runCatching { v.getDescription(this) }.getOrNull() ?: "Storage"
            val state = v.state ?: Environment.MEDIA_UNKNOWN
            val dir = volumeDir(v)
            val mounted = dir != null &&
                (state == Environment.MEDIA_MOUNTED || state == Environment.MEDIA_MOUNTED_READ_ONLY)
            var total = 0L
            var free = 0L
            if (mounted) {
                runCatching {
                    val st = StatFs(dir!!.absolutePath)
                    total = st.totalBytes
                    free = st.availableBytes
                }
            }
            dir?.let { seen.add(it.absolutePath) }
            out.add(
                mapOf(
                    "path" to (dir?.absolutePath ?: ""),
                    "name" to desc,
                    "total" to total,
                    "free" to free,
                    "removable" to v.isRemovable,
                    "primary" to v.isPrimary,
                    "usb" to isUsb(v, desc),
                    "state" to state,
                    "mounted" to mounted,
                    "readOnly" to (state == Environment.MEDIA_MOUNTED_READ_ONLY),
                    "uuid" to v.uuid,
                )
            )
        }

        // Fallback for anything StorageManager missed: roots of app dirs.
        for (dir in getExternalFilesDirs(null)) {
            if (dir == null) continue
            val idx = dir.absolutePath.indexOf("/Android/data/")
            if (idx <= 0) continue
            val root = File(dir.absolutePath.substring(0, idx))
            if (!seen.add(root.absolutePath)) continue
            val st = runCatching { StatFs(root.absolutePath) }.getOrNull() ?: continue
            val removable = runCatching { Environment.isExternalStorageRemovable(root) }.getOrDefault(false)
            out.add(
                mapOf(
                    "path" to root.absolutePath,
                    "name" to if (removable) "External storage" else "Internal storage",
                    "total" to st.totalBytes,
                    "free" to st.availableBytes,
                    "removable" to removable,
                    "primary" to false,
                    "usb" to false,
                    "state" to Environment.MEDIA_MOUNTED,
                    "mounted" to true,
                    "readOnly" to false,
                    "uuid" to null,
                )
            )
        }
        // Primary storage first.
        return out.sortedByDescending { it["primary"] == true }
    }
}
