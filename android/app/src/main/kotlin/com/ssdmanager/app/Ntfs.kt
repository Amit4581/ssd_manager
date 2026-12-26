package com.ssdmanager.app

import java.io.IOException
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Read-only NTFS reader working on a raw [BlockView]. Supports fragmented
 * files and directories, attribute lists, sparse files and resident data.
 * Compressed and encrypted files are reported as unsupported.
 */
class NtfsVolume(private val disk: BlockView) {
    val bytesPerSector: Int
    val clusterSize: Int
    val mftRecordSize: Int
    val indexRecordSize: Int
    val totalClusters: Long
    private val mftLcn: Long
    private var mftRuns: List<Run> = emptyList()
    var label: String = ""
        private set

    data class Run(val vcn: Long, val lcn: Long, val length: Long) // lcn < 0 = sparse

    class Attr(
        val type: Int,
        val name: String,
        val flags: Int,
        val resident: ByteArray?, // resident value
        val startVcn: Long,
        val runs: List<Run>,
        val dataSize: Long,
        val initSize: Long,
    ) {
        val compressed get() = flags and 0x0001 != 0
        val encrypted get() = flags and 0x4000 != 0
    }

    class Entry(
        val ref: Long, // MFT record number
        val name: String,
        val isDir: Boolean,
        val size: Long,
        val modified: Long, // ms since epoch
        val hidden: Boolean,
    )

    companion object {
        const val ROOT = 5L
        private const val AT_ATTRIBUTE_LIST = 0x20
        private const val AT_FILE_NAME = 0x30
        private const val AT_VOLUME_NAME = 0x60
        private const val AT_DATA = 0x80
        private const val AT_INDEX_ROOT = 0x90
        private const val AT_INDEX_ALLOCATION = 0xA0
        private const val AT_BITMAP = 0xB0

        fun ntfsTimeToMs(t: Long): Long = t / 10000 - 11644473600000L
    }

    // Declared before init: the constructor already reads records.
    private val recordCache = object : LinkedHashMap<Long, ByteArray>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ByteArray>?) = size > 512
    }

    init {
        val boot = disk.read(0, 512)
        val b = ByteBuffer.wrap(boot).order(ByteOrder.LITTLE_ENDIAN)
        if (String(boot, 3, 8, Charsets.US_ASCII) != "NTFS    ") throw IOException("Not an NTFS volume")
        bytesPerSector = b.getShort(11).toInt() and 0xffff
        val spc = boot[13].toInt() and 0xff
        val sectorsPerCluster = if (spc > 0x80) 1 shl (256 - spc) else spc
        clusterSize = bytesPerSector * sectorsPerCluster
        totalClusters = b.getLong(40) / sectorsPerCluster
        mftLcn = b.getLong(48)
        val cpm = boot[64].toInt()
        mftRecordSize = if (cpm < 0) 1 shl (-cpm) else cpm * clusterSize
        val cpi = boot[68].toInt()
        indexRecordSize = if (cpi < 0) 1 shl (-cpi) else cpi * clusterSize
        if (clusterSize <= 0 || mftRecordSize <= 0 || bytesPerSector <= 0) throw IOException("Damaged NTFS boot sector")

        // Bootstrap: record 0 ($MFT) sits at mftLcn; its $DATA tells where the rest of the MFT is.
        val rec0 = fixup(disk.read(mftLcn * clusterSize, mftRecordSize))
        mftRuns = listOf(Run(0, mftLcn, (mftRecordSize + clusterSize - 1L) / clusterSize))
        val data = attributesOf(0, rec0).filter { it.type == AT_DATA && it.name.isEmpty() }
        val runs = data.sortedBy { it.startVcn }.flatMap { it.runs }
        if (runs.isNotEmpty()) mftRuns = runs
        try {
            val vol = attributesOf(3).firstOrNull { it.type == AT_VOLUME_NAME }
            vol?.resident?.let { label = String(it, Charsets.UTF_16LE) }
        } catch (e: Exception) {
            android.util.Log.w("Ntfs", "Could not read volume label", e)
        }
    }

    // ---------------------------------------------------------------- records

    /** Applies the update-sequence fixups in place and returns [buf]. */
    private fun fixup(buf: ByteArray): ByteArray {
        val b = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN)
        val usaOff = b.getShort(4).toInt() and 0xffff
        val usaCount = b.getShort(6).toInt() and 0xffff
        if (usaOff + usaCount * 2 > buf.size) throw IOException("Damaged NTFS record")
        val stride = bytesPerSector
        for (i in 1 until usaCount) {
            val end = i * stride - 2
            if (end + 1 >= buf.size) break
            buf[end] = buf[usaOff + i * 2]
            buf[end + 1] = buf[usaOff + i * 2 + 1]
        }
        return buf
    }

    /** Byte position of a VCN-relative offset inside a run list, or -1 when sparse. */
    private fun mapOffset(runs: List<Run>, offset: Long): Pair<Long, Long> {
        val vcn = offset / clusterSize
        for (r in runs) {
            if (vcn >= r.vcn && vcn < r.vcn + r.length) {
                val within = offset - r.vcn * clusterSize
                val left = r.length * clusterSize - within
                return Pair(if (r.lcn < 0) -1 else r.lcn * clusterSize + within, left)
            }
        }
        throw IOException("Offset outside of run list")
    }

    fun record(n: Long): ByteArray {
        synchronized(recordCache) { recordCache[n] }?.let { return it }
        val pos = n * mftRecordSize
        val buf = ByteArray(mftRecordSize)
        var done = 0
        while (done < mftRecordSize) {
            val (disk, left) = mapOffset(mftRuns, pos + done)
            val take = minOf(left, (mftRecordSize - done).toLong()).toInt()
            if (disk < 0) throw IOException("Sparse MFT")
            this.disk.read(disk, buf, done, take)
            done += take
        }
        if (String(buf, 0, 4, Charsets.US_ASCII) != "FILE") throw IOException("MFT record $n is damaged")
        fixup(buf)
        synchronized(recordCache) { recordCache[n] = buf }
        return buf
    }

    private fun parseRuns(buf: ByteArray, start: Int, startVcn: Long): List<Run> {
        val out = mutableListOf<Run>()
        var p = start
        var vcn = startVcn
        var lcn = 0L
        while (p < buf.size) {
            val h = buf[p].toInt() and 0xff
            if (h == 0) break
            val lenBytes = h and 0x0f
            val offBytes = h ushr 4
            p++
            var len = 0L
            for (i in 0 until lenBytes) len = len or ((buf[p + i].toLong() and 0xff) shl (8 * i))
            p += lenBytes
            if (offBytes == 0) {
                out += Run(vcn, -1, len)
            } else {
                var off = 0L
                for (i in 0 until offBytes) off = off or ((buf[p + i].toLong() and 0xff) shl (8 * i))
                // sign-extend
                val shift = 64 - offBytes * 8
                off = (off shl shift) shr shift
                lcn += off
                out += Run(vcn, lcn, len)
            }
            p += offBytes
            vcn += len
        }
        return out
    }

    /** Attributes stored directly in one record (no attribute-list expansion). */
    private fun rawAttributes(rec: ByteArray): List<Attr> {
        val b = ByteBuffer.wrap(rec).order(ByteOrder.LITTLE_ENDIAN)
        var p = b.getShort(20).toInt() and 0xffff
        val out = mutableListOf<Attr>()
        while (p + 16 <= rec.size) {
            val type = b.getInt(p)
            if (type == -1 || type == 0) break
            val len = b.getInt(p + 4)
            if (len <= 0 || p + len > rec.size) break
            val nonRes = rec[p + 8].toInt() != 0
            val nameLen = rec[p + 9].toInt() and 0xff
            val nameOff = b.getShort(p + 10).toInt() and 0xffff
            val flags = b.getShort(p + 12).toInt() and 0xffff
            val name = if (nameLen > 0) String(rec, p + nameOff, nameLen * 2, Charsets.UTF_16LE) else ""
            if (!nonRes) {
                val vLen = b.getInt(p + 16)
                val vOff = b.getShort(p + 20).toInt() and 0xffff
                val v = rec.copyOfRange(p + vOff, p + vOff + vLen)
                out += Attr(type, name, flags, v, 0, emptyList(), vLen.toLong(), vLen.toLong())
            } else {
                val startVcn = b.getLong(p + 16)
                val runOff = b.getShort(p + 32).toInt() and 0xffff
                val dataSize = b.getLong(p + 48)
                val initSize = b.getLong(p + 56)
                val runs = parseRuns(rec.copyOfRange(p, p + len), runOff, startVcn)
                out += Attr(type, name, flags, null, startVcn, runs, dataSize, initSize)
            }
            p += len
        }
        return out
    }

    /** All attributes of record [n], following an $ATTRIBUTE_LIST if present. */
    fun attributesOf(n: Long, preloaded: ByteArray? = null): List<Attr> {
        val rec = preloaded ?: record(n)
        val direct = rawAttributes(rec)
        val list = direct.firstOrNull { it.type == AT_ATTRIBUTE_LIST } ?: return direct
        val listBytes = list.resident ?: readAll(list)
        val lb = ByteBuffer.wrap(listBytes).order(ByteOrder.LITTLE_ENDIAN)
        val others = linkedSetOf<Long>()
        var p = 0
        while (p + 26 <= listBytes.size) {
            val recLen = lb.getShort(p + 4).toInt() and 0xffff
            if (recLen <= 0) break
            val ref = lb.getLong(p + 16) and 0xffffffffffffL
            if (ref != n) others += ref
            p += recLen
        }
        val out = direct.filter { it.type != AT_ATTRIBUTE_LIST }.toMutableList()
        for (o in others) {
            try {
                out += rawAttributes(record(o))
            } catch (_: Exception) {
            }
        }
        return out
    }

    /** Data runs of a (possibly multi-extent) non-resident attribute. */
    private fun merged(attrs: List<Attr>): Triple<List<Run>, Long, Long> {
        val sorted = attrs.sortedBy { it.startVcn }
        val first = sorted.first { it.startVcn == 0L }
        return Triple(sorted.flatMap { it.runs }, first.dataSize, first.initSize)
    }

    private fun readAll(a: Attr): ByteArray {
        if (a.resident != null) return a.resident
        val size = a.dataSize.toInt()
        val out = ByteArray(size)
        readRuns(a.runs, a.initSize, 0, out, 0, size)
        return out
    }

    /** Reads [len] bytes at [pos] of a stream described by [runs]. */
    private fun readRuns(runs: List<Run>, initSize: Long, pos: Long, dest: ByteArray, off: Int, len: Int) {
        var done = 0
        while (done < len) {
            val at = pos + done
            if (at >= initSize) {
                java.util.Arrays.fill(dest, off + done, off + len, 0)
                return
            }
            val (diskPos, left) = mapOffset(runs, at)
            val take = minOf(left, (len - done).toLong(), initSize - at).toInt()
            if (diskPos < 0) {
                java.util.Arrays.fill(dest, off + done, off + done + take, 0)
            } else {
                disk.read(diskPos, dest, off + done, take)
            }
            done += take
        }
    }

    // ---------------------------------------------------------------- directories

    fun isDirectory(n: Long): Boolean {
        val rec = record(n)
        return (ByteBuffer.wrap(rec).order(ByteOrder.LITTLE_ENDIAN).getShort(22).toInt() and 0x2) != 0
    }

    fun list(dir: Long): List<Entry> {
        val attrs = attributesOf(dir)
        val root = attrs.firstOrNull { it.type == AT_INDEX_ROOT && it.name == "\$I30" }
            ?: throw IOException("Not a folder")
        val seen = LinkedHashMap<Long, Entry>()
        val r = root.resident!!
        parseIndexEntries(r, 16, seen)

        val alloc = attrs.filter { it.type == AT_INDEX_ALLOCATION && it.name == "\$I30" }
        if (alloc.isNotEmpty()) {
            val (runs, size, init) = merged(alloc)
            val bitmapAttr = attrs.firstOrNull { it.type == AT_BITMAP && it.name == "\$I30" }
            val bitmap = bitmapAttr?.let { readAll(it) }
            val blocks = (size / indexRecordSize).toInt()
            val buf = ByteArray(indexRecordSize)
            for (i in 0 until blocks) {
                if (bitmap != null) {
                    val byte = i / 8
                    if (byte >= bitmap.size || (bitmap[byte].toInt() shr (i % 8)) and 1 == 0) continue
                }
                readRuns(runs, init, i.toLong() * indexRecordSize, buf, 0, indexRecordSize)
                if (String(buf, 0, 4, Charsets.US_ASCII) != "INDX") continue
                fixup(buf)
                parseIndexEntries(buf, 24, seen)
            }
        }
        return seen.values.toList()
    }

    private fun parseIndexEntries(buf: ByteArray, headerAt: Int, out: MutableMap<Long, Entry>) {
        val b = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN)
        val first = headerAt + b.getInt(headerAt)
        val end = minOf(headerAt + b.getInt(headerAt + 4), buf.size)
        var p = first
        while (p + 16 <= end) {
            val ref = b.getLong(p) and 0xffffffffffffL
            val entryLen = b.getShort(p + 8).toInt() and 0xffff
            val keyLen = b.getShort(p + 10).toInt() and 0xffff
            val flags = b.getShort(p + 12).toInt() and 0xffff
            if (entryLen < 16) break
            if (flags and 0x2 != 0) break // last entry
            if (keyLen >= 66) {
                val k = p + 16
                val nameLen = buf[k + 64].toInt() and 0xff
                val ns = buf[k + 65].toInt() and 0xff
                if (ns != 2 && k + 66 + nameLen * 2 <= buf.size) { // skip DOS 8.3 aliases
                    val name = String(buf, k + 66, nameLen * 2, Charsets.UTF_16LE)
                    val fileFlags = b.getInt(k + 56)
                    val isDir = fileFlags and 0x10000000 != 0
                    val hidden = fileFlags and 0x2 != 0 || fileFlags and 0x4 != 0 ||
                        (ref < 24 && name.startsWith("$")) || name == "System Volume Information"
                    val mtime = ntfsTimeToMs(b.getLong(k + 16))
                    val size = if (isDir) 0 else b.getLong(k + 48)
                    // One entry per file; prefer the long (Win32) name over a POSIX duplicate.
                    if (name != "." && (!out.containsKey(ref) || ns == 1 || ns == 3)) {
                        out[ref] = Entry(ref, name, isDir, size, mtime, hidden)
                    }
                }
            }
            p += entryLen
        }
    }

    /** MFT number of the folder holding record [n]. */
    fun parentOf(n: Long): Long? {
        val fn = attributesOf(n).firstOrNull { it.type == AT_FILE_NAME }?.resident ?: return null
        return ByteBuffer.wrap(fn).order(ByteOrder.LITTLE_ENDIAN).getLong(0) and 0xffffffffffffL
    }

    // ---------------------------------------------------------------- files

    /** Real size of a file's unnamed data stream. */
    fun fileSize(n: Long): Long {
        val data = attributesOf(n).filter { it.type == AT_DATA && it.name.isEmpty() }
        if (data.isEmpty()) return 0
        data.firstOrNull { it.resident != null }?.let { return it.dataSize }
        return merged(data).second
    }

    /**
     * Streams the unnamed data of file [n] into [out]. [progress] gets bytes
     * copied so far; [cancelled] is polled between chunks.
     */
    private var cachedFree: Long? = null

    /** Free space, by counting clear bits in $Bitmap (record 6). Null if unknown. */
    fun freeBytes(): Long? {
        cachedFree?.let { return it }
        return try {
            val data = attributesOf(6).filter { it.type == AT_DATA && it.name.isEmpty() }
            if (data.isEmpty()) return null
            val (runs, size, init) = merged(data)
            val buf = ByteArray(1024 * 1024)
            var used = 0L
            var pos = 0L
            val bytesNeeded = (totalClusters + 7) / 8
            while (pos < minOf(size, bytesNeeded)) {
                val n = minOf(buf.size.toLong(), minOf(size, bytesNeeded) - pos).toInt()
                readRuns(runs, init, pos, buf, 0, n)
                for (i in 0 until n) used += Integer.bitCount(buf[i].toInt() and 0xFF)
                pos += n
            }
            ((totalClusters - used).coerceAtLeast(0) * clusterSize).also { cachedFree = it }
        } catch (e: Exception) {
            null
        }
    }

    fun copyFile(n: Long, out: OutputStream, progress: (Long) -> Unit, cancelled: () -> Boolean) {
        val data = attributesOf(n).filter { it.type == AT_DATA && it.name.isEmpty() }
        if (data.isEmpty()) return
        val res = data.firstOrNull { it.resident != null }
        if (res != null) {
            out.write(res.resident!!)
            progress(res.dataSize)
            return
        }
        if (data.any { it.compressed }) throw IOException("This file is NTFS-compressed, which isn't supported yet")
        if (data.any { it.encrypted }) throw IOException("This file is encrypted by Windows and can't be read")
        val (runs, size, init) = merged(data)
        val chunk = 1024 * 1024
        val buf = ByteArray(chunk)
        var pos = 0L
        while (pos < size) {
            if (cancelled()) throw InterruptedException()
            val n2 = minOf(chunk.toLong(), size - pos).toInt()
            // Align big reads to sectors so they bypass the cache.
            readRuns(runs, init, pos, buf, 0, n2)
            out.write(buf, 0, n2)
            pos += n2
            progress(pos)
        }
    }
}
