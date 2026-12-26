package com.ssdmanager.app

import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Minimal USB Mass Storage (Bulk-Only Transport) driver speaking SCSI.
 * Used to read drives Android itself cannot mount (for example NTFS),
 * the same way file managers with their own drivers do.
 */
/** A disk addressed in blocks: the USB drive, or an image file for testing. */
interface RawDisk {
    val blockSize: Int
    val blockCount: Long
    fun readBlocks(lba: Long, count: Int, dest: ByteArray, offset: Int)
    fun writeBlocks(lba: Long, count: Int, src: ByteArray, offset: Int)
    fun close()
}

/** Disk image file, used to test NTFS writes without touching a real drive. */
class FileDisk(path: String) : RawDisk {
    private val f = java.io.RandomAccessFile(path, "rw")
    override val blockSize = 512
    override val blockCount = f.length() / 512
    @Synchronized
    override fun readBlocks(lba: Long, count: Int, dest: ByteArray, offset: Int) {
        f.seek(lba * blockSize)
        f.readFully(dest, offset, count * blockSize)
    }
    @Synchronized
    override fun writeBlocks(lba: Long, count: Int, src: ByteArray, offset: Int) {
        f.seek(lba * blockSize)
        f.write(src, offset, count * blockSize)
    }
    override fun close() = f.close()
}

class UsbMassStorage private constructor(
    private val connection: UsbDeviceConnection,
    private val iface: UsbInterface,
    private val inEp: UsbEndpoint,
    private val outEp: UsbEndpoint,
) : RawDisk {
    override var blockSize = 512
        private set
    override var blockCount = 0L
        private set
    var vendor = ""
        private set
    var product = ""
        private set

    private var tag = 1
    private val lun: Byte = 0

    companion object {
        private const val TIMEOUT = 8000
        private const val CHUNK = 64 * 1024

        /** The bulk-only mass-storage interface of [device], if it has one. */
        fun findInterface(device: UsbDevice): UsbInterface? {
            for (i in 0 until device.interfaceCount) {
                val f = device.getInterface(i)
                if (f.interfaceClass == UsbConstants.USB_CLASS_MASS_STORAGE &&
                    f.interfaceSubclass == 6 && f.interfaceProtocol == 0x50
                ) return f
            }
            return null
        }

        fun open(manager: UsbManager, device: UsbDevice): UsbMassStorage {
            val iface = findInterface(device) ?: throw IOException("Not a USB storage device")
            var inEp: UsbEndpoint? = null
            var outEp: UsbEndpoint? = null
            for (i in 0 until iface.endpointCount) {
                val e = iface.getEndpoint(i)
                if (e.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
                if (e.direction == UsbConstants.USB_DIR_IN) inEp = e else outEp = e
            }
            if (inEp == null || outEp == null) throw IOException("Drive has no bulk endpoints")
            val conn = manager.openDevice(device) ?: throw IOException("Could not open the USB drive")
            // force = true detaches Android's own driver, which could not read the drive anyway.
            if (!conn.claimInterface(iface, true)) {
                conn.close()
                throw IOException("Could not take over the USB drive")
            }
            conn.setInterface(iface)
            val dev = UsbMassStorage(conn, iface, inEp, outEp)
            try {
                dev.init()
            } catch (e: Exception) {
                dev.close()
                throw e
            }
            return dev
        }
    }

    private fun init() {
        // Some bridges need a few TEST UNIT READY calls while the SSD spins up.
        var ready = false
        for (attempt in 0 until 6) {
            try {
                command(byteArrayOf(0x00, 0, 0, 0, 0, 0), null, 0, 0, false)
                ready = true
                break
            } catch (e: IOException) {
                requestSense()
                Thread.sleep(300)
            }
        }
        if (!ready) throw IOException("The USB drive did not become ready")

        val inq = ByteArray(36)
        command(byteArrayOf(0x12, 0, 0, 0, 36, 0), inq, 0, 36, true)
        vendor = String(inq, 8, 8).trim()
        product = String(inq, 16, 16).trim()

        val cap = ByteArray(8)
        command(byteArrayOf(0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0), cap, 0, 8, true)
        val bb = ByteBuffer.wrap(cap).order(ByteOrder.BIG_ENDIAN)
        val last = bb.getInt(0).toLong() and 0xffffffffL
        blockSize = bb.getInt(4)
        if (last == 0xffffffffL) {
            // Larger than 2 TB: READ CAPACITY (16).
            val cap16 = ByteArray(32)
            val cdb = ByteArray(16)
            cdb[0] = 0x9e.toByte(); cdb[1] = 0x10; cdb[13] = 32
            command(cdb, cap16, 0, 32, true)
            val b16 = ByteBuffer.wrap(cap16).order(ByteOrder.BIG_ENDIAN)
            blockCount = b16.getLong(0) + 1
            blockSize = b16.getInt(8)
        } else {
            blockCount = last + 1
        }
        if (blockSize <= 0 || blockSize > 65536) throw IOException("Unusual sector size $blockSize")
    }

    private fun requestSense() {
        try {
            val s = ByteArray(18)
            command(byteArrayOf(0x03, 0, 0, 0, 18, 0), s, 0, 18, true, retry = false)
        } catch (_: Exception) {
        }
    }

    /** Reads [count] blocks starting at [lba] into [dest] at [offset]. */
    @Synchronized
    override fun readBlocks(lba: Long, count: Int, dest: ByteArray, offset: Int) {
        val perCmd = maxOf(1, (256 * 1024) / blockSize)
        var done = 0
        while (done < count) {
            val n = minOf(perCmd, count - done)
            val at = lba + done
            val cdb: ByteArray
            if (at + n > 0xffffffffL) {
                cdb = ByteArray(16)
                cdb[0] = 0x88.toByte()
                for (i in 0 until 8) cdb[2 + i] = (at ushr (56 - 8 * i)).toByte()
                for (i in 0 until 4) cdb[10 + i] = (n ushr (24 - 8 * i)).toByte()
            } else {
                cdb = byteArrayOf(
                    0x28, 0,
                    (at ushr 24).toByte(), (at ushr 16).toByte(), (at ushr 8).toByte(), at.toByte(),
                    0, (n ushr 8).toByte(), n.toByte(), 0,
                )
            }
            command(cdb, dest, offset + done * blockSize, n * blockSize, true)
            done += n
        }
    }

    /** Writes [count] blocks from [src] at [offset] to [lba]. */
    @Synchronized
    override fun writeBlocks(lba: Long, count: Int, src: ByteArray, offset: Int) {
        val perCmd = maxOf(1, (256 * 1024) / blockSize)
        var done = 0
        while (done < count) {
            val n = minOf(perCmd, count - done)
            val at = lba + done
            val cdb = byteArrayOf(
                0x2a, 0,
                (at ushr 24).toByte(), (at ushr 16).toByte(), (at ushr 8).toByte(), at.toByte(),
                0, (n ushr 8).toByte(), n.toByte(), 0,
            )
            command(cdb, src, offset + done * blockSize, n * blockSize, false)
            done += n
        }
    }

    private fun command(
        cdb: ByteArray, data: ByteArray?, offset: Int, length: Int, dataIn: Boolean,
        retry: Boolean = true,
    ) {
        try {
            transact(cdb, data, offset, length, dataIn)
        } catch (e: IOException) {
            if (!retry) throw e
            resetRecovery()
            transact(cdb, data, offset, length, dataIn)
        }
    }

    private fun transact(cdb: ByteArray, data: ByteArray?, offset: Int, length: Int, dataIn: Boolean) {
        val myTag = tag++
        val cbw = ByteBuffer.allocate(31).order(ByteOrder.LITTLE_ENDIAN)
        cbw.putInt(0x43425355)
        cbw.putInt(myTag)
        cbw.putInt(length)
        cbw.put(if (dataIn) 0x80.toByte() else 0)
        cbw.put(lun)
        cbw.put(cdb.size.toByte())
        cbw.put(cdb)
        val cbwBytes = cbw.array()
        if (connection.bulkTransfer(outEp, cbwBytes, 31, TIMEOUT) != 31) {
            throw IOException("USB write failed")
        }
        if (length > 0 && data != null) {
            var moved = 0
            while (moved < length) {
                val n = minOf(CHUNK, length - moved)
                val r = if (dataIn) {
                    connection.bulkTransfer(inEp, data, offset + moved, n, TIMEOUT)
                } else {
                    connection.bulkTransfer(outEp, data, offset + moved, n, TIMEOUT)
                }
                if (r < 0) throw IOException("USB transfer failed")
                moved += r
                // A true short packet means the device has no more data for this command.
                if (dataIn && (r == 0 || r % inEp.maxPacketSize != 0)) break
            }
        }
        val csw = ByteArray(13)
        var got = connection.bulkTransfer(inEp, csw, 13, TIMEOUT)
        if (got != 13) got = connection.bulkTransfer(inEp, csw, 13, TIMEOUT)
        if (got != 13) throw IOException("USB status missing")
        val cb = ByteBuffer.wrap(csw).order(ByteOrder.LITTLE_ENDIAN)
        if (cb.getInt(0) != 0x53425355 || cb.getInt(4) != myTag) throw IOException("USB status mismatch")
        val status = csw[12].toInt()
        if (status != 0) throw IOException("SCSI command 0x%02x failed (%d)".format(cdb[0], status))
    }

    private fun resetRecovery() {
        // Bulk-Only Mass Storage Reset, then clear halts on both pipes.
        connection.controlTransfer(0x21, 0xff, 0, iface.id, null, 0, TIMEOUT)
        connection.controlTransfer(0x02, 0x01, 0, inEp.address, null, 0, TIMEOUT)
        connection.controlTransfer(0x02, 0x01, 0, outEp.address, null, 0, TIMEOUT)
    }

    override fun close() {
        try {
            connection.releaseInterface(iface)
        } catch (_: Exception) {
        }
        connection.close()
    }
}

/** Byte-addressed view of part of a [UsbMassStorage] device, with a small cache. */
class BlockView(private val dev: RawDisk, private val startLba: Long, val length: Long) {
    private val bs = dev.blockSize
    private val cacheBlocks = maxOf(1, 64 * 1024 / bs)
    private val cache = object : LinkedHashMap<Long, ByteArray>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, ByteArray>?) = size > 96
    }

    /** Reads [len] bytes at byte [pos] inside this view into [dest] at [off]. */
    fun read(pos: Long, dest: ByteArray, off: Int, len: Int) {
        if (len <= 0) return
        // Big aligned reads go straight to the device.
        if (len >= 256 * 1024 && pos % bs == 0L && len % bs == 0) {
            dev.readBlocks(startLba + pos / bs, len / bs, dest, off)
            return
        }
        var p = pos
        var o = off
        var left = len
        val span = cacheBlocks.toLong() * bs
        while (left > 0) {
            val chunkNo = p / span
            val chunk = synchronized(cache) { cache[chunkNo] } ?: run {
                val buf = ByteArray(span.toInt())
                val first = chunkNo * cacheBlocks
                val totalBlocks = (length + bs - 1) / bs
                val n = minOf(cacheBlocks.toLong(), totalBlocks - first).toInt()
                if (n <= 0) throw IOException("Read past end of partition")
                dev.readBlocks(startLba + first, n, buf, 0)
                synchronized(cache) { cache[chunkNo] = buf }
                buf
            }
            val inChunk = (p - chunkNo * span).toInt()
            val n = minOf(left, chunk.size - inChunk)
            System.arraycopy(chunk, inChunk, dest, o, n)
            p += n; o += n; left -= n
        }
    }

    fun read(pos: Long, len: Int): ByteArray = ByteArray(len).also { read(pos, it, 0, len) }

    /**
     * Writes [len] bytes at byte [pos]. Partial sectors are read, patched and
     * written back. Cached chunks that overlap are dropped.
     */
    @Synchronized
    fun write(pos: Long, src: ByteArray, off: Int, len: Int) {
        if (len <= 0) return
        if (pos < 0 || pos + len > length) throw IOException("Write outside of partition")
        val firstBlock = pos / bs
        val lastBlock = (pos + len - 1) / bs
        val count = (lastBlock - firstBlock + 1).toInt()
        val aligned = pos % bs == 0L && len % bs == 0
        if (aligned) {
            dev.writeBlocks(startLba + firstBlock, count, src, off)
        } else {
            val buf = ByteArray(count * bs)
            // Only the edge sectors need their old contents.
            dev.readBlocks(startLba + firstBlock, 1, buf, 0)
            if (count > 1) dev.readBlocks(startLba + lastBlock, 1, buf, (count - 1) * bs)
            System.arraycopy(src, off, buf, (pos - firstBlock * bs).toInt(), len)
            dev.writeBlocks(startLba + firstBlock, count, buf, 0)
        }
        val span = cacheBlocks.toLong() * bs
        synchronized(cache) {
            for (c in (pos / span)..((pos + len - 1) / span)) cache.remove(c)
        }
    }

    fun clearCache() = synchronized(cache) { cache.clear() }
}

/** Finds NTFS partitions on a raw device (MBR, GPT, or a whole-disk filesystem). */
object PartitionFinder {
    data class Part(val startLba: Long, val blocks: Long)

    private fun isNtfs(dev: RawDisk, lba: Long): Boolean {
        val b = ByteArray(dev.blockSize)
        dev.readBlocks(lba, 1, b, 0)
        return String(b, 3, 8, Charsets.US_ASCII) == "NTFS    "
    }

    fun ntfsPartitions(dev: RawDisk): List<Part> {
        val bs = dev.blockSize
        val mbr = ByteArray(bs)
        dev.readBlocks(0, 1, mbr, 0)
        if (String(mbr, 3, 8, Charsets.US_ASCII) == "NTFS    ") return listOf(Part(0, dev.blockCount))
        if ((mbr[510].toInt() and 0xff) != 0x55 || (mbr[511].toInt() and 0xff) != 0xaa) return emptyList()
        val bb = ByteBuffer.wrap(mbr).order(ByteOrder.LITTLE_ENDIAN)
        val found = mutableListOf<Part>()
        var gpt = false
        for (i in 0 until 4) {
            val o = 446 + i * 16
            val type = mbr[o + 4].toInt() and 0xff
            if (type == 0) continue
            if (type == 0xee) { gpt = true; continue }
            val start = bb.getInt(o + 8).toLong() and 0xffffffffL
            val size = bb.getInt(o + 12).toLong() and 0xffffffffL
            if (start > 0 && isNtfs(dev, start)) found += Part(start, size)
        }
        if (gpt) {
            val hdr = ByteArray(bs)
            dev.readBlocks(1, 1, hdr, 0)
            val h = ByteBuffer.wrap(hdr).order(ByteOrder.LITTLE_ENDIAN)
            if (String(hdr, 0, 8, Charsets.US_ASCII) == "EFI PART") {
                val entriesLba = h.getLong(72)
                val count = minOf(h.getInt(80), 128)
                val entrySize = h.getInt(84)
                val bytes = count * entrySize
                val blocks = (bytes + bs - 1) / bs
                val buf = ByteArray(blocks * bs)
                dev.readBlocks(entriesLba, blocks, buf, 0)
                val e = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN)
                for (i in 0 until count) {
                    val o = i * entrySize
                    val first = e.getLong(o + 32)
                    val last = e.getLong(o + 40)
                    if (first <= 0 || last < first) continue
                    if (isNtfs(dev, first)) found += Part(first, last - first + 1)
                }
            }
        }
        return found
    }
}
