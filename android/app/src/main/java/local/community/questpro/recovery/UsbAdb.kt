package local.community.questpro.recovery

import android.content.Context
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.util.Base64
import com.cgutman.adblib.AdbBase64
import com.cgutman.adblib.AdbConnection
import com.cgutman.adblib.AdbCrypto
import com.cgutman.adblib.AdbStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.NoSuchAlgorithmException
import java.security.spec.InvalidKeySpecException
import kotlin.math.min

/** Finds the ADB interface exported by a Quest over USB-C. */
object UsbAdbLocator {
    fun findAdbDevice(manager: UsbManager): UsbDevice? {
        for (device in manager.deviceList.values) {
            if (findAdbInterface(device) != null) return device
        }
        return null
    }

    fun findAdbInterface(device: UsbDevice): UsbInterface? {
        for (i in 0 until device.interfaceCount) {
            val intf = device.getInterface(i)
            if (intf.interfaceClass == UsbConstants.USB_CLASS_VENDOR_SPEC &&
                intf.interfaceSubclass == 0x42 && intf.interfaceProtocol == 0x01
            ) return intf
        }
        return null
    }

    fun hasEndpoints(intf: UsbInterface): Boolean {
        var hasIn = false
        var hasOut = false
        for (i in 0 until intf.endpointCount) {
            val ep = intf.getEndpoint(i)
            if (ep.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
            if (ep.direction == UsbConstants.USB_DIR_IN) hasIn = true
            if (ep.direction == UsbConstants.USB_DIR_OUT) hasOut = true
        }
        return hasIn && hasOut
    }
}

class UsbEndpointStreams(
    private val connection: UsbDeviceConnection,
    private val intf: UsbInterface,
    private val inputEndpoint: UsbEndpoint,
    private val outputEndpoint: UsbEndpoint,
) : Closeable {
    @Volatile private var closed = false
    private var pending = ByteArray(0)
    private var pendingOffset = 0

    val inputStream = object : InputStream() {
        override fun read(): Int {
            val one = ByteArray(1)
            val n = read(one, 0, 1)
            return if (n < 0) -1 else one[0].toInt() and 0xff
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (pendingOffset >= pending.size) {
                val scratch = ByteArray(maxOf(inputEndpoint.maxPacketSize, 16384))
                val n = connection.bulkTransfer(inputEndpoint, scratch, scratch.size, 0)
                if (n < 0) {
                    if (closed) return -1
                    throw IOException("USB IN transfer failed")
                }
                pending = scratch.copyOf(n)
                pendingOffset = 0
            }
            val copy = min(length, pending.size - pendingOffset)
            System.arraycopy(pending, pendingOffset, buffer, offset, copy)
            pendingOffset += copy
            return copy
        }

        override fun close() = this@UsbEndpointStreams.close()
    }

    val outputStream = object : OutputStream() {
        override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)

        override fun write(buffer: ByteArray, offset: Int, length: Int) {
            if (closed) throw IOException("USB transport is closed")
            var cursor = offset
            val end = offset + length
            while (cursor < end) {
                val count = min(end - cursor, 16384)
                val chunk = buffer.copyOfRange(cursor, cursor + count)
                val n = connection.bulkTransfer(outputEndpoint, chunk, chunk.size, 5000)
                if (n < 0) throw IOException("USB OUT transfer failed")
                cursor += n
            }
        }

        override fun close() = this@UsbEndpointStreams.close()
    }

    override fun close() {
        if (closed) return
        closed = true
        try {
            connection.releaseInterface(intf)
        } catch (_: Throwable) {
        }
        try {
            connection.close()
        } catch (_: Throwable) {
        }
    }
}

/** One ADB-over-USB connection to the connected headset. */
class AdbUsbClient(
    private val context: Context,
    private val manager: UsbManager,
    private val device: UsbDevice,
) : Closeable {
    private var connection: UsbDeviceConnection? = null
    private var streams: UsbEndpointStreams? = null
    private var adb: AdbConnection? = null

    private val base64 = object : AdbBase64 {
        override fun encodeToString(data: ByteArray): String =
            Base64.encodeToString(data, Base64.NO_WRAP)
    }

    @Synchronized
    fun connect() {
        if (adb != null) return
        if (!manager.hasPermission(device)) throw IOException("USB permission has not been granted")

        val intf = UsbAdbLocator.findAdbInterface(device)
            ?: throw IOException("No ADB interface was found on the USB device")
        if (!UsbAdbLocator.hasEndpoints(intf)) throw IOException("The ADB interface has no bulk IN/OUT endpoints")

        var inEp: UsbEndpoint? = null
        var outEp: UsbEndpoint? = null
        for (i in 0 until intf.endpointCount) {
            val ep = intf.getEndpoint(i)
            if (ep.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
            if (ep.direction == UsbConstants.USB_DIR_IN) inEp = ep
            if (ep.direction == UsbConstants.USB_DIR_OUT) outEp = ep
        }
        val input = inEp ?: throw IOException("No bulk IN endpoint")
        val output = outEp ?: throw IOException("No bulk OUT endpoint")

        val conn = manager.openDevice(device) ?: throw IOException("Could not open the USB device")
        try {
            conn.claimInterface(intf, true)
        } catch (error: Throwable) {
            conn.close()
            throw IOException("Could not claim the ADB interface", error)
        }

        val newStreams = UsbEndpointStreams(conn, intf, input, output)
        var crypto: AdbCrypto
        val privateFile = File(context.filesDir, "adbkey")
        val publicFile = File(context.filesDir, "adbkey.pub")
        try {
            crypto = if (privateFile.exists() && publicFile.exists()) {
                try {
                    AdbCrypto.loadAdbKeyPair(base64, privateFile, publicFile)
                } catch (_: IOException) {
                    AdbCrypto.generateAdbKeyPair(base64).also { it.saveAdbKeyPair(privateFile, publicFile) }
                } catch (_: InvalidKeySpecException) {
                    AdbCrypto.generateAdbKeyPair(base64).also { it.saveAdbKeyPair(privateFile, publicFile) }
                } catch (_: NoSuchAlgorithmException) {
                    AdbCrypto.generateAdbKeyPair(base64).also { it.saveAdbKeyPair(privateFile, publicFile) }
                }
            } else {
                AdbCrypto.generateAdbKeyPair(base64).also { it.saveAdbKeyPair(privateFile, publicFile) }
            }
            val newAdb = AdbConnection.create(newStreams.inputStream, newStreams.outputStream, newStreams, crypto)
            newAdb.connect()
            connection = conn
            streams = newStreams
            adb = newAdb
        } catch (error: Throwable) {
            try { newStreams.close() } catch (_: Throwable) {}
            if (error is IOException) throw error
            throw IOException(error.message ?: error.javaClass.simpleName, error)
        }
    }

    /** Open a shell service stream. Caller must close it. */
    @Synchronized
    fun openShell(command: String): AdbStream {
        val conn = adb ?: throw IOException("ADB is not connected")
        return conn.open("shell:$command")
    }

    /** Run a shell command and collect output until the stream closes. */
    fun shell(command: String, timeoutMs: Long = 30_000): String {
        val stream = openShell(command)
        val output = ByteArrayOutputStream()
        var readError: Throwable? = null
        val reader = Thread {
            try {
                while (true) {
                    val chunk = stream.read()
                    output.write(chunk)
                }
            } catch (error: Throwable) {
                readError = error
            }
        }
        reader.start()
        reader.join(timeoutMs)
        if (reader.isAlive) {
            try { stream.close() } catch (_: Throwable) {}
            reader.join(1500)
            throw IOException("Shell command timed out: $command")
        }
        return output.toString("UTF-8")
    }

    fun isConnected(): Boolean = adb != null

    @Synchronized
    override fun close() {
        try { adb?.close() } catch (_: Throwable) {}
        adb = null
        try { streams?.close() } catch (_: Throwable) {}
        streams = null
        connection = null
    }
}
