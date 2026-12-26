package com.ssdmanager.app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * "ssd_manager/usb": lets Flutter open USB drives Android can't mount
 * (NTFS) through our own driver, list folders and copy files out.
 */
class UsbDriveChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "ssd_manager/usb")
    private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var storage: RawDisk? = null
    private var view: BlockView? = null
    private var volume: NtfsVolume? = null
    private var openDevice: String? = null
    @Volatile private var cancelled = false

    private val permissionAction = "${context.packageName}.USB_PERMISSION"
    private var pendingOpen: Pair<String, MethodChannel.Result>? = null

    private val permissionReceiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) {
            if (intent.action != permissionAction) return
            val pending = pendingOpen ?: return
            pendingOpen = null
            val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
            val dev = findDevice(pending.first)
            if (granted && dev != null && usb.hasPermission(dev)) {
                doOpen(dev, pending.second)
            } else {
                pending.second.error("DENIED", "Permission to use the USB drive was not given", null)
            }
        }
    }

    init {
        val filter = IntentFilter(permissionAction)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(permissionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(permissionReceiver, filter)
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "devices" -> result.success(devices())
                "open" -> open(call.argument<String>("device"), result)
                "list" -> {
                    val ref = (call.argument<Number>("ref") ?: NtfsVolume.ROOT).toLong()
                    background(result) { list(ref) }
                }
                "copy" -> {
                    val refs = (call.argument<List<Number>>("refs") ?: emptyList()).map { it.toLong() }
                    val dest = call.argument<String>("dest")!!
                    cancelled = false
                    background(result) { copy(refs, dest) }
                }
                "copyIn" -> {
                    val paths = call.argument<List<String>>("paths") ?: emptyList()
                    val dirRef = (call.argument<Number>("dirRef") ?: NtfsVolume.ROOT).toLong()
                    cancelled = false
                    background(result) { copyIn(paths, dirRef) }
                }
                "mkdir" -> {
                    val dirRef = (call.argument<Number>("dirRef") ?: NtfsVolume.ROOT).toLong()
                    val name = call.argument<String>("name")!!
                    background(result) { writeSession { vol -> Ntfs3g.mkdir(vol, dirRef, name) } }
                }
                "delete" -> {
                    val dirRef = (call.argument<Number>("dirRef") ?: NtfsVolume.ROOT).toLong()
                    val refs = (call.argument<List<Number>>("refs") ?: emptyList()).map { it.toLong() }
                    background(result) { delete(dirRef, refs); null }
                }
                "copyWithin", "moveWithin" -> {
                    val refs = (call.argument<List<Number>>("refs") ?: emptyList()).map { it.toLong() }
                    val src = (call.argument<Number>("srcDir") ?: NtfsVolume.ROOT).toLong()
                    val dst = (call.argument<Number>("dstDir") ?: NtfsVolume.ROOT).toLong()
                    cancelled = false
                    background(result) {
                        if (call.method == "copyWithin") copyWithin(refs, src, dst) else moveWithin(refs, src, dst)
                    }
                }
                "rename" -> {
                    val dirRef = (call.argument<Number>("dirRef") ?: NtfsVolume.ROOT).toLong()
                    val name = call.argument<String>("name")!!
                    val newName = call.argument<String>("newName")!!
                    background(result) { rename(dirRef, name, newName); null }
                }
                "newFile" -> {
                    val dirRef = (call.argument<Number>("dirRef") ?: NtfsVolume.ROOT).toLong()
                    val name = call.argument<String>("name")!!
                    background(result) { writeSession { vol -> Ntfs3g.newFile(vol, dirRef, name) } }
                }
                "openImage" -> {
                    // Test hook, debug builds only: a disk image file instead of USB.
                    val path = call.argument<String>("path")!!
                    if ((context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0) {
                        result.error("USB", "Not available", null)
                    } else {
                        background(result) {
                            close()
                            val d = FileDisk(path)
                            storage = d
                            attach(d, "image", "Disk image")
                        }
                    }
                }
                "cancel" -> {
                    cancelled = true
                    result.success(null)
                }
                "close" -> {
                    background(result) { close(); null }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        runCatching { context.unregisterReceiver(permissionReceiver) }
        io.execute { close() }
        io.shutdown()
    }

    private fun <T> background(result: MethodChannel.Result, work: () -> T) {
        io.execute {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (e: InterruptedException) {
                main.post { result.error("CANCELLED", "Cancelled", null) }
            } catch (e: Exception) {
                main.post { result.error("USB", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun findDevice(name: String): UsbDevice? = usb.deviceList.values.firstOrNull { it.deviceName == name }

    private fun devices(): List<Map<String, Any?>> = usb.deviceList.values
        .filter { UsbMassStorage.findInterface(it) != null }
        .map {
            mapOf(
                "device" to it.deviceName,
                "product" to (it.productName ?: "USB drive"),
                "manufacturer" to it.manufacturerName,
                "permission" to usb.hasPermission(it),
                "open" to (it.deviceName == openDevice),
            )
        }

    private fun open(name: String?, result: MethodChannel.Result) {
        val dev = (if (name != null) findDevice(name) else null)
            ?: usb.deviceList.values.firstOrNull { UsbMassStorage.findInterface(it) != null }
        if (dev == null) {
            result.error("NO_DEVICE", "No USB drive is connected", null)
            return
        }
        if (usb.hasPermission(dev)) {
            doOpen(dev, result)
            return
        }
        pendingOpen = Pair(dev.deviceName, result)
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val intent = Intent(permissionAction).setPackage(context.packageName)
        usb.requestPermission(dev, PendingIntent.getBroadcast(context, 0, intent, flags))
    }

    private fun doOpen(dev: UsbDevice, result: MethodChannel.Result) {
        background(result) {
            if (openDevice == dev.deviceName && volume != null) return@background info(dev)
            close()
            val s = UsbMassStorage.open(usb, dev)
            storage = s
            attach(s, dev.deviceName, dev.productName)
        }
    }

    private fun attach(disk: RawDisk, name: String, product: String?): Map<String, Any?> {
        val parts = PartitionFinder.ntfsPartitions(disk)
        if (parts.isEmpty()) {
            close()
            throw java.io.IOException("No NTFS partition found on this drive")
        }
        val p = parts.first()
        val bv = BlockView(disk, p.startLba, p.blocks * disk.blockSize)
        view = bv
        volume = NtfsVolume(bv)
        openDevice = name
        return info(name, product)
    }

    private fun info(dev: UsbDevice): Map<String, Any?> = info(dev.deviceName, dev.productName)

    private fun info(name: String, product: String?): Map<String, Any?> {
        val v = volume!!
        val u = storage as? UsbMassStorage
        return mapOf(
            "device" to name,
            "label" to v.label.ifBlank { product ?: "USB drive" },
            "total" to v.totalClusters * v.clusterSize,
            "free" to v.freeBytes(),
            "product" to listOf(u?.vendor, u?.product).filterNotNull().joinToString(" ").trim(),
            "fs" to "NTFS",
        )
    }

    private fun requireVolume(): NtfsVolume = volume ?: throw java.io.IOException("The drive is not open")

    private fun list(ref: Long): List<Map<String, Any?>> = requireVolume().list(ref).map {
        mapOf(
            "ref" to it.ref,
            "name" to it.name,
            "dir" to it.isDir,
            "size" to it.size,
            "mtime" to it.modified,
            "hidden" to it.hidden,
        )
    }

    private fun uniqueTarget(dir: File, name: String): File {
        var f = File(dir, name)
        if (!f.exists()) return f
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (f.exists()) f = File(dir, "$base ($i)$ext").also { i++ }
        return f
    }

    private fun progress(done: Long, total: Long, name: String) {
        main.post { channel.invokeMethod("progress", mapOf("done" to done, "total" to total, "name" to name)) }
    }

    /** Copies entries (by MFT number) into [dest]. Returns written top-level paths. */
    private fun copy(refs: List<Long>, dest: String): List<String> {
        val v = requireVolume()
        val destDir = File(dest).apply { mkdirs() }

        // Work out names and the total size first so progress is honest.
        data class Job(val ref: Long, val target: File, val size: Long)
        val jobs = mutableListOf<Job>()
        val dirs = mutableListOf<File>()
        val tops = mutableListOf<String>()

        fun nameOf(parentList: List<NtfsVolume.Entry>?, ref: Long): NtfsVolume.Entry? =
            parentList?.firstOrNull { it.ref == ref }

        fun walk(e: NtfsVolume.Entry, into: File) {
            if (cancelled) throw InterruptedException()
            val target = File(into, e.name)
            if (e.isDir) {
                dirs += target
                progress(0, 0, "Looking in ${e.name}…")
                for (c in v.list(e.ref)) if (!c.hidden || !c.name.startsWith("$")) walk(c, target)
            } else {
                jobs += Job(e.ref, target, v.fileSize(e.ref))
            }
        }

        // Top-level entries arrive as refs; find their names via their parent listing on demand.
        val cache = HashMap<Long, List<NtfsVolume.Entry>>()
        for (ref in refs) {
            val entry = cache.values.asSequence().mapNotNull { nameOf(it, ref) }.firstOrNull()
                ?: findEntry(v, ref, cache)
                ?: throw java.io.IOException("Item not found on the drive")
            val top = uniqueTarget(destDir, entry.name)
            tops += top.absolutePath
            if (entry.isDir) {
                dirs += top
                for (c in v.list(entry.ref)) walk(c, top)
            } else {
                jobs += Job(entry.ref, top, v.fileSize(entry.ref))
            }
        }

        for (d in dirs) d.mkdirs()
        val total = jobs.sumOf { it.size }
        var done = 0L
        var lastReport = 0L
        val written = mutableListOf<String>()
        try {
            for (j in jobs) {
                if (cancelled) throw InterruptedException()
                val base = done
                val part = File(j.target.parentFile, j.target.name + ".part")
                FileOutputStream(part).use { out ->
                    v.copyFile(j.ref, out, { n ->
                        val now = System.currentTimeMillis()
                        if (now - lastReport > 150) {
                            lastReport = now
                            progress(base + n, total, j.target.name)
                        }
                    }, { cancelled })
                }
                if (!part.renameTo(j.target)) throw java.io.IOException("Could not save ${j.target.name}")
                written += j.target.absolutePath
                done += j.size
                progress(done, total, j.target.name)
            }
        } catch (e: Exception) {
            // Remove a half-written file, keep the finished ones.
            jobs.forEach { File(it.target.parentFile, it.target.name + ".part").delete() }
            throw e
        } finally {
            if (written.isNotEmpty()) {
                MediaScannerConnection.scanFile(context, written.toTypedArray(), null, null)
            }
        }
        return tops
    }

    /** Looks up an entry by MFT number using the parent reference in its $FILE_NAME. */
    private fun findEntry(v: NtfsVolume, ref: Long, cache: HashMap<Long, List<NtfsVolume.Entry>>): NtfsVolume.Entry? {
        val parent = v.parentOf(ref) ?: return null
        val list = cache.getOrPut(parent) { v.list(parent) }
        return list.firstOrNull { it.ref == ref }
    }

    // ---------------------------------------------------------------- writing

    /**
     * Mounts the volume read-write with libntfs-3g, runs [work] and always
     * unmounts, which flushes every change and marks the volume clean.
     * Our reader is rebuilt afterwards so listings show the new state.
     */
    private fun <T> writeSession(work: (Long) -> T): T {
        val bv = view ?: throw java.io.IOException("The drive is not open")
        val disk = storage!!
        val vol = Ntfs3g.mount(NtfsBlockDevice(bv), bv.length, disk.blockSize, false)
        try {
            return work(vol)
        } finally {
            try {
                Ntfs3g.unmount(vol)
            } finally {
                bv.clearCache()
                volume = NtfsVolume(bv)
            }
        }
    }

    /** A name not yet used in folder [dirRef], like "photo (1).jpg". */
    private fun freeName(vol: Long, dirRef: Long, name: String): String {
        if (Ntfs3g.lookup(vol, dirRef, name) < 0) return name
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (true) {
            val n = "$base ($i)$ext"
            if (Ntfs3g.lookup(vol, dirRef, n) < 0) return n
            i++
        }
    }

    /** Copies phone files and folders [paths] into folder [dirRef] on the drive. */
    private fun copyIn(paths: List<String>, dirRef: Long): List<String> {
        val all = paths.map { File(it) }
        for (f in all) if (!f.exists()) throw java.io.IOException("${f.name} no longer exists")
        val total = all.sumOf { top -> top.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
        val free = requireVolume().freeBytes()
        if (free != null && total > free) {
            throw java.io.IOException("Not enough space on the drive")
        }
        var done = 0L
        var last = 0L
        val created = mutableListOf<String>()
        writeSession { vol ->
            fun put(src: File, into: Long, top: Boolean) {
                if (cancelled) throw InterruptedException()
                val name = if (top) freeName(vol, into, src.name) else src.name
                if (top) created += name
                if (src.isDirectory) {
                    val existing = if (top) -1L else Ntfs3g.lookup(vol, into, name)
                    val ref = if (existing >= 0) existing else Ntfs3g.mkdir(vol, into, name)
                    src.listFiles()?.sortedBy { it.name }?.forEach { put(it, ref, false) }
                } else {
                    val base = done
                    progress(base, total, src.name)
                    Ntfs3g.writeFile(vol, into, name, src.absolutePath) { n ->
                        val now = System.currentTimeMillis()
                        if (now - last > 150) {
                            last = now
                            progress(base + n, total, src.name)
                        }
                        !cancelled
                    }
                    done += src.length()
                    progress(done, total, src.name)
                }
            }
            for (f in all) put(f, dirRef, true)
        }
        return created
    }

    /** Deletes entries, and everything inside folders, from folder [dirRef]. */
    private fun delete(dirRef: Long, refs: List<Long>) {
        val v = requireVolume()
        // Collect the tree with our reader first; parents come before children.
        val order = mutableListOf<Pair<Long, String>>() // (folder, name)
        fun collect(parent: Long, e: NtfsVolume.Entry) {
            order += parent to e.name
            if (e.isDir) for (c in v.list(e.ref)) collect(e.ref, c)
        }
        for (e in v.list(dirRef).filter { it.ref in refs }) collect(dirRef, e)
        writeSession { vol ->
            for ((parent, name) in order.asReversed()) Ntfs3g.remove(vol, parent, name)
        }
    }

    /** True when folder [inside] is [folder] itself or somewhere below it. */
    private fun isWithin(v: NtfsVolume, inside: Long, folder: Long): Boolean {
        var cur: Long? = inside
        var guard = 0
        while (cur != null && guard++ < 512) {
            if (cur == folder) return true
            if (cur == NtfsVolume.ROOT) return false
            cur = v.parentOf(cur)
        }
        return false
    }

    /** Copies entries of folder [srcDir] into folder [dstDir] on the same drive. */
    private fun copyWithin(refs: List<Long>, srcDir: Long, dstDir: Long): List<String> {
        val v = requireVolume()
        val tops = v.list(srcDir).filter { it.ref in refs }
        if (tops.isEmpty()) throw java.io.IOException("Those items are no longer on the drive")
        for (t in tops) {
            if (t.isDir && isWithin(v, dstDir, t.ref)) {
                throw java.io.IOException("A folder can't be copied into itself")
            }
        }
        // Plan the whole tree with the reader first, so progress is honest.
        class Node(val e: NtfsVolume.Entry, val size: Long, val kids: List<Node>)
        fun plan(e: NtfsVolume.Entry): Node {
            if (cancelled) throw InterruptedException()
            return if (e.isDir) {
                progress(0, 0, "Looking in ${e.name}…")
                Node(e, 0, v.list(e.ref).filter { !(it.hidden && it.name.startsWith("$")) }.map { plan(it) })
            } else Node(e, v.fileSize(e.ref), emptyList())
        }
        val nodes = tops.map { plan(it) }
        fun sum(n: Node): Long = n.size + n.kids.sumOf { sum(it) }
        val total = nodes.sumOf { sum(it) }
        val free = v.freeBytes()
        if (free != null && total > free) throw java.io.IOException("Not enough space on the drive")
        var done = 0L
        var last = 0L
        val created = mutableListOf<String>()
        writeSession { vol ->
            fun put(n: Node, into: Long, top: Boolean) {
                if (cancelled) throw InterruptedException()
                val name = if (top) freeName(vol, into, n.e.name) else n.e.name
                if (top) created += name
                if (n.e.isDir) {
                    val ref = Ntfs3g.mkdir(vol, into, name)
                    n.kids.forEach { put(it, ref, false) }
                } else {
                    val base = done
                    progress(base, total, n.e.name)
                    Ntfs3g.copyFile(vol, n.e.ref, into, name) { b ->
                        val now = System.currentTimeMillis()
                        if (now - last > 150) {
                            last = now
                            progress(base + b, total, n.e.name)
                        }
                        !cancelled
                    }
                    done += n.size
                    progress(done, total, n.e.name)
                }
            }
            for (n in nodes) put(n, dstDir, true)
        }
        return created
    }

    /** Moves entries of folder [srcDir] into folder [dstDir]. Instant: only names change. */
    private fun moveWithin(refs: List<Long>, srcDir: Long, dstDir: Long): List<String> {
        val v = requireVolume()
        val tops = v.list(srcDir).filter { it.ref in refs }
        if (tops.isEmpty()) throw java.io.IOException("Those items are no longer on the drive")
        if (srcDir == dstDir) return tops.map { it.name }
        for (t in tops) {
            if (t.isDir && isWithin(v, dstDir, t.ref)) {
                throw java.io.IOException("A folder can't be moved into itself")
            }
        }
        val moved = mutableListOf<String>()
        writeSession { vol ->
            for (t in tops) {
                val name = freeName(vol, dstDir, t.name)
                Ntfs3g.rename(vol, srcDir, t.name, dstDir, name)
                moved += name
            }
        }
        return moved
    }

    /** Renames [name] in folder [dirRef]. */
    private fun rename(dirRef: Long, name: String, newName: String) {
        if (name == newName) return
        writeSession { vol ->
            if (name.equals(newName, ignoreCase = true)) {
                // Names are case-insensitive on NTFS: go through a temporary name.
                val tmp = freeName(vol, dirRef, ".ssdm-rename-" + System.nanoTime())
                Ntfs3g.rename(vol, dirRef, name, dirRef, tmp)
                Ntfs3g.rename(vol, dirRef, tmp, dirRef, newName)
            } else {
                if (Ntfs3g.lookup(vol, dirRef, newName) >= 0) {
                    throw java.io.IOException("Something named \"$newName\" is already here")
                }
                Ntfs3g.rename(vol, dirRef, name, dirRef, newName)
            }
        }
    }

    /** Debug-only end-to-end check of NTFS writing against a disk image. Logs under "NtfsSelfTest". */
    fun selfTest(image: String) = io.execute {
        val tag = "NtfsSelfTest"
        fun sha(f: File): String {
            val md = java.security.MessageDigest.getInstance("SHA-256")
            f.inputStream().use { i ->
                val b = ByteArray(65536)
                while (true) {
                    val n = i.read(b)
                    if (n < 0) break
                    md.update(b, 0, n)
                }
            }
            return md.digest().joinToString("") { "%02x".format(it) }
        }
        fun names(l: List<NtfsVolume.Entry>) = l.joinToString { e -> if (e.isDir) e.name + "/" else e.name + "(" + e.size + ")" }
        try {
            close()
            val d = FileDisk(image)
            storage = d
            val info = attach(d, "image", null)
            android.util.Log.i(tag, "opened $info")
            val work = File(context.cacheDir, "selftest").apply { deleteRecursively(); mkdirs() }
            val small = File(work, "hello ünïcode.txt").apply { writeText("hello from SSD Manager\n") }
            val big = File(work, "big.bin").apply {
                val r = java.util.Random(42)
                val b = ByteArray(5 * 1024 * 1024 + 123)
                r.nextBytes(b)
                writeBytes(b)
            }
            val folder = File(work, "Holiday photos").apply { mkdirs() }
            File(folder, "a.jpg").writeBytes(ByteArray(300_000) { (it % 251).toByte() })
            File(folder, "sub").mkdirs()
            File(folder, "sub/b.txt").writeText("nested")
            val t0 = System.currentTimeMillis()
            val created = copyIn(listOf(small.path, big.path, folder.path), NtfsVolume.ROOT)
            android.util.Log.i(tag, "copyIn ok in " + (System.currentTimeMillis() - t0) + " ms: $created")
            val again = copyIn(listOf(small.path), NtfsVolume.ROOT)
            android.util.Log.i(tag, "copy again -> $again")
            val root = requireVolume().list(NtfsVolume.ROOT)
            android.util.Log.i(tag, "root: " + names(root))
            val out = File(work, "back").apply { mkdirs() }
            val wanted = setOf("big.bin", "hello ünïcode.txt", "Holiday photos")
            copy(root.filter { it.name in wanted }.map { it.ref }, out.path)
            val checks = listOf(
                sha(big) == sha(File(out, "big.bin")),
                sha(small) == sha(File(out, "hello ünïcode.txt")),
                sha(File(folder, "a.jpg")) == sha(File(out, "Holiday photos/a.jpg")),
                File(out, "Holiday photos/sub/b.txt").readText() == "nested",
            )
            android.util.Log.i(tag, "read-back checks: $checks")

            // Copy, move and rename on the drive itself.
            fun ref(dir: Long, name: String) = requireVolume().list(dir).first { it.name == name }.ref
            val copies = writeSession { vol -> Ntfs3g.mkdir(vol, NtfsVolume.ROOT, "Copies") }
            copyWithin(listOf(ref(NtfsVolume.ROOT, "Holiday photos"), ref(NtfsVolume.ROOT, "big.bin")), NtfsVolume.ROOT, copies)
            android.util.Log.i(tag, "Copies: " + names(requireVolume().list(copies)))
            val inner = writeSession { vol -> Ntfs3g.mkdir(vol, copies, "Inner") }
            moveWithin(listOf(ref(copies, "Holiday photos")), copies, inner)
            rename(NtfsVolume.ROOT, "hello ünïcode.txt", "renamed.txt")
            rename(NtfsVolume.ROOT, "renamed.txt", "RENAMED.txt")
            writeSession { vol -> Ntfs3g.newFile(vol, inner, "empty.txt") }
            var intoSelf = false
            try { moveWithin(listOf(copies), NtfsVolume.ROOT, inner) } catch (e: java.io.IOException) { intoSelf = true }
            val back2 = File(work, "back2").apply { mkdirs() }
            copy(listOf(copies), back2.path)
            copy(listOf(ref(NtfsVolume.ROOT, "RENAMED.txt")), back2.path)
            android.util.Log.i(tag, "root2: " + names(requireVolume().list(NtfsVolume.ROOT)) + " | inner: " + names(requireVolume().list(inner)))
            val checks2 = listOf(
                sha(big) == sha(File(back2, "Copies/big.bin")),
                sha(File(folder, "a.jpg")) == sha(File(back2, "Copies/Inner/Holiday photos/a.jpg")),
                File(back2, "Copies/Inner/Holiday photos/sub/b.txt").readText() == "nested",
                File(back2, "Copies/Inner/empty.txt").length() == 0L,
                File(back2, "RENAMED.txt").readText() == "hello from SSD Manager\n",
                requireVolume().list(copies).none { it.name == "Holiday photos" },
                requireVolume().list(NtfsVolume.ROOT).any { it.name == "Holiday photos" },
                intoSelf,
            )
            android.util.Log.i(tag, "drive-ops checks: $checks2")
            val nf = writeSession { vol -> Ntfs3g.mkdir(vol, NtfsVolume.ROOT, "New folder") }
            android.util.Log.i(tag, "mkdir ref $nf")
            val doomed = setOf("Holiday photos", "hello ünïcode (1).txt", "Copies")
            delete(NtfsVolume.ROOT, requireVolume().list(NtfsVolume.ROOT).filter { it.name in doomed }.map { it.ref })
            android.util.Log.i(tag, "after delete: " + names(requireVolume().list(NtfsVolume.ROOT)))
            android.util.Log.i(tag, "free now " + requireVolume().freeBytes())
            work.deleteRecursively()
            android.util.Log.i(tag, if (checks.all { it } && checks2.all { it }) "RESULT PASS" else "RESULT FAIL")
        } catch (e: Throwable) {
            android.util.Log.e(tag, "RESULT ERROR", e)
        } finally {
            close()
        }
    }

    private fun close() {
        view = null
        volume = null
        openDevice = null
        storage?.close()
        storage = null
    }
}
