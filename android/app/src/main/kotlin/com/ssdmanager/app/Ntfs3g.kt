package com.ssdmanager.app

/** Called by native code while copying; return false to cancel. */
fun interface NtfsProgress {
    fun onProgress(bytes: Long): Boolean
}

/** Byte-level access to the NTFS partition, used by libntfs-3g through JNI. */
class NtfsBlockDevice(private val view: BlockView) {
    fun read(pos: Long, buf: ByteArray, len: Int): Int {
        val n = minOf(len.toLong(), view.length - pos).toInt()
        if (n <= 0) return 0
        view.read(pos, buf, 0, n)
        return n
    }

    fun write(pos: Long, buf: ByteArray, len: Int): Int {
        view.write(pos, buf, 0, len)
        return len
    }

    fun flush() {
        // Writes go straight to the drive (SCSI WRITE); nothing is buffered here.
    }
}

/**
 * libntfs-3g (GPLv2+) bindings. A volume is mounted read-write only for the
 * duration of a write batch and always unmounted afterwards, so the drive is
 * left clean even if the app is closed later.
 */
object Ntfs3g {
    init {
        System.loadLibrary("ssd_ntfs")
    }

    @JvmStatic external fun mount(dev: NtfsBlockDevice, size: Long, sector: Int, readOnly: Boolean): Long
    @JvmStatic external fun unmount(vol: Long)
    @JvmStatic external fun lookup(vol: Long, dirRef: Long, name: String): Long
    @JvmStatic external fun mkdir(vol: Long, dirRef: Long, name: String): Long
    @JvmStatic external fun remove(vol: Long, dirRef: Long, name: String)
    @JvmStatic external fun rename(vol: Long, srcDir: Long, name: String, dstDir: Long, newName: String)
    @JvmStatic external fun newFile(vol: Long, dirRef: Long, name: String): Long
    @JvmStatic external fun copyFile(vol: Long, srcRef: Long, dirRef: Long, name: String, cb: NtfsProgress): Long
    @JvmStatic external fun writeFile(vol: Long, dirRef: Long, name: String, path: String, cb: NtfsProgress): Long
}
