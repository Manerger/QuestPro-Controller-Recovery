package local.community.questpro.recovery

import android.app.Application
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.cgutman.adblib.AdbStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

enum class Step { CONNECT, CONSENT, CHOOSE, DIAGNOSIS, READY, CAPTURING, RESULT }

data class PendingGate(val serial: String, val originalGate: String)

data class Outcome(
    val finalResult: String,
    val originalGate: String,
    val restoredGate: String,
    val gateRestored: Boolean,
    val gateError: String?,
    val errorMessage: String?,
    val after: RecoveryCore.After,
)

class RecoveryViewModel(application: Application) : AndroidViewModel(application) {
    private val usbManager = application.getSystemService(Context.USB_SERVICE) as UsbManager
    private val prefs = application.getSharedPreferences("questpro_recovery", Context.MODE_PRIVATE)
    private var device: UsbDevice? = null
    private var client: AdbUsbClient? = null
    private var requestedOnce = false
    private var logcatStream: AdbStream? = null
    private var logcatThread: Thread? = null
    private var logcatBuffer = ByteArrayOutputStream()

    var step by mutableStateOf(Step.CONNECT)
        private set
    var usbFound by mutableStateOf(false)
        private set
    var adbConnected by mutableStateOf(false)
        private set
    var connecting by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var status by mutableStateOf("Connect the Quest by USB-C OTG, then tap Scan USB.")
        private set
    var deviceLabel by mutableStateOf("")
        private set
    var side by mutableStateOf("Right")
        private set
    var signature by mutableStateOf<RecoveryCore.Signature?>(null)
        private set
    var beforeBlock by mutableStateOf("")
        private set
    var overrideText by mutableStateOf("")
        private set
    var windowSeconds by mutableStateOf(60)
        private set
    var captureStage by mutableStateOf("")
        private set
    var captureRemaining by mutableStateOf(0)
        private set
    var outcome by mutableStateOf<Outcome?>(null)
        private set
    var reportDir by mutableStateOf<String?>(null)
        private set
    var reportFile by mutableStateOf<String?>(null)
        private set
    var pending by mutableStateOf<PendingGate?>(null)
        private set
    var pendingMessage by mutableStateOf("")
        private set

    private val permissionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != ACTION_USB_PERMISSION) return
            requestedOnce = false
            val d = device
            if (d != null && usbManager.hasPermission(d)) {
                connectUsb()
            } else {
                error = "USB permission was not granted. Reconnect the headset and approve the system prompt."
                status = "USB permission is required."
            }
        }
    }

    init {
        ContextCompat.registerReceiver(
            application,
            permissionReceiver,
            IntentFilter(ACTION_USB_PERMISSION),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        loadPending()
    }

    fun onHostResume() {
        if (adbConnected) return
        val found = UsbAdbLocator.findAdbDevice(usbManager)
        device = found
        usbFound = found != null
        deviceLabel = found?.let {
            String.format(Locale.US, "%04x:%04x", it.vendorId, it.productId)
        } ?: ""
        if (found == null) {
            status = "No Quest ADB interface found. Connect the headset by USB-C OTG and unlock it."
            return
        }
        if (usbManager.hasPermission(found)) {
            connectUsb()
        } else if (!requestedOnce) {
            requestedOnce = true
            val intent = Intent(ACTION_USB_PERMISSION).setPackage(getApplication<Application>().packageName)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= 31) flags = flags or PendingIntent.FLAG_MUTABLE
            val pi = PendingIntent.getBroadcast(getApplication(), 0, intent, flags)
            usbManager.requestPermission(found, pi)
            status = "Approve the USB access prompt, then keep the Quest unlocked."
        }
    }

    fun scanUsb() {
        requestedOnce = false
        error = null
        onHostResume()
    }

    private fun connectUsb() {
        val d = device ?: return
        if (connecting || adbConnected) return
        if (!usbManager.hasPermission(d)) {
            onHostResume()
            return
        }
        connecting = true
        error = null
        status = "Connecting ADB over USB… Approve the USB debugging prompt on the headset for this phone."
        viewModelScope.launch {
            try {
                val c = AdbUsbClient(getApplication(), usbManager, d)
                withContext(Dispatchers.IO) { c.connect() }
                client = c
                adbConnected = true
                connecting = false
                status = "ADB connected. Ready to read the controller state."
            } catch (t: Throwable) {
                connecting = false
                adbConnected = false
                status = "ADB connection failed."
                error = "ADB connection failed: ${t.message ?: t.javaClass.simpleName}\n\nMake sure USB debugging is enabled on the Quest and approve this phone's RSA prompt in the headset."
            }
        }
    }

    fun toConsent() { error = null; step = Step.CONSENT }
    fun backToConnect() { error = null; step = Step.CONNECT }
    fun toChoose() { error = null; step = Step.CHOOSE }
    fun backToConsent() { error = null; step = Step.CONSENT }
    fun backToChoose() { error = null; step = Step.CHOOSE }
    fun backToDiagnosis() { error = null; step = Step.DIAGNOSIS }
    fun selectSide(value: String) { side = value; overrideText = ""; error = null }
    fun setOverride(value: String) { overrideText = value }
    fun changeWindowSeconds(value: Int) { windowSeconds = value.coerceIn(30, 120) }

    fun continueFromDiagnosis() {
        val sig = signature ?: return
        if (!sig.matched && overrideText.trim().uppercase() != "RECOVER") return
        if (!sig.matched) {
            val report = reportFile
            if (report != null) runCatching { File(report).appendText("OVERRIDE_ACCEPTED=RECOVER\n") }
        }
        error = null
        step = Step.READY
    }

    fun takeSnapshot() {
        if (busy || !adbConnected) return
        val c = client ?: return
        error = null
        busy = true
        step = Step.DIAGNOSIS
        signature = null
        beforeBlock = ""
        overrideText = ""
        outcome = null
        viewModelScope.launch {
            try {
                val text = withContext(Dispatchers.IO) { c.shell("dumpsys OVRRemoteService") }
                val block = RecoveryCore.controllerBlock(text, side)
                val sig = RecoveryCore.signature(block)
                val (dir, report, before) = createReportFiles()
                withContext(Dispatchers.IO) {
                    before.writeText(text)
                    report.writeText(buildString {
                        appendLine("Quest Pro Controller Recovery — Android USB-host 1.0")
                        appendLine("STARTED=${Date()}")
                        appendLine("SIDE=$side")
                        appendLine("BEFORE_EXIT=0")
                        appendLine()
                        appendLine("=== BEFORE ===")
                        appendLine(block)
                        appendLine("BEFORE_SECURITY_REJECTION=${sig.securityRejection}")
                        appendLine("BEFORE_BLOCKED=${sig.blocked}")
                        appendLine("BEFORE_TRACKING_NONE=${sig.trackingNone}")
                        appendLine("KNOWN_FAILURE_SIGNATURE=${sig.matched}")
                    })
                }
                beforeBlock = block
                signature = sig
                reportDir = dir.absolutePath
                reportFile = report.absolutePath
                busy = false
            } catch (t: Throwable) {
                busy = false
                step = Step.CHOOSE
                error = "Could not take the BEFORE snapshot: ${t.message ?: t.javaClass.simpleName}"
            }
        }
    }

    fun startRecovery() {
        if (busy || !adbConnected || step != Step.READY) return
        val c = client ?: return
        val reportPath = reportFile ?: return
        val reportFile = File(reportPath)
        busy = true
        error = null
        step = Step.CAPTURING
        val originalWindow = windowSeconds
        viewModelScope.launch(Dispatchers.IO) {
            var originalGate = ""
            var restoredGate = ""
            var gateRestored = false
            var gateTouched = false
            var gateError: String? = null
            var errorMessage: String? = null

            fun log(vararg lines: String) { runCatching { reportFile.appendText(lines.joinToString("\n") + "\n") } }

            try {
                captureStage = "readingGate"; captureRemaining = originalWindow
                val originalRes = runCatching { c.shell("device_config get ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}") }
                    .getOrElse { errorMessage = "Could not safely read the original pairing-recovery setting: ${it.message}"; "" }
                val originalValue = originalRes.trim()
                log("ORIGINAL_GATE_READ_EXIT=0")
                if (originalValue.isEmpty() || RecoveryCore.looksLikeFailure(originalValue)) {
                    errorMessage = errorMessage ?: "Could not safely read the original pairing-recovery setting, so no change was attempted."
                    log("ERROR=$errorMessage")
                } else {
                    originalGate = originalValue
                    log("ORIGINAL_GATE=[$originalGate]")
                    savePending(PendingGate(device?.serialNumber ?: "", originalGate))
                    gateTouched = true
                    captureStage = "enablingGate"
                    val put = c.shell("device_config put ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY} true")
                    log("GATE_PUT_EXIT=0")
                    val temp = c.shell("device_config get ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}").trim()
                    log("TEMP_GATE=[$temp]")
                    val rejection = RecoveryCore.gateRejectionMessage(put + "\n" + temp)
                    if (rejection != null) {
                        gateError = rejection; errorMessage = rejection; log("GATE_ERROR=$rejection")
                    } else if (temp != "true") {
                        gateError = "The recovery gate did not report true after it was enabled. ${temp.take(200)}"
                        errorMessage = gateError
                        log("GATE_ERROR=$gateError")
                    } else {
                        runCatching { c.shell("logcat -c", 8_000) }
                        captureStage = "capturing"
                        logcatBuffer = ByteArrayOutputStream()
                        try {
                            val stream = c.openShell("logcat -v threadtime")
                            logcatStream = stream
                            logcatThread = Thread {
                                try {
                                    while (true) logcatBuffer.write(stream.read())
                                } catch (_: Throwable) {
                                }
                            }.also { it.start() }
                            log("CAPTURE_STARTED=1")
                            for (remaining in originalWindow downTo 1) {
                                captureRemaining = remaining
                                Thread.sleep(1000)
                            }
                            try { stream.close() } catch (_: Throwable) {}
                            logcatThread?.join(1500)
                            logcatStream = null
                            log("CAPTURE_STOPPED=1")
                            val pairFile = File(reportFile.parentFile, "QuestPro_PAIRING_${reportFile.name.removePrefix("QuestPro_Recovery_Report_").removeSuffix(".txt")}.txt")
                            pairFile.writeBytes(logcatBuffer.toByteArray())
                        } catch (t: Throwable) {
                            errorMessage = "Could not start logcat: ${t.message ?: t.javaClass.simpleName}"
                            log("ERROR=$errorMessage")
                        } finally {
                            try { logcatStream?.close() } catch (_: Throwable) {}
                            logcatThread?.join(1000)
                            logcatStream = null
                        }
                    }
                }
            } catch (t: Throwable) {
                errorMessage = errorMessage ?: (t.message ?: t.javaClass.simpleName)
                log("ERROR=$errorMessage")
            }

            if (gateTouched) {
                captureStage = "restoringGate"
                try {
                    if (RecoveryCore.isUnsetGateValue(originalGate)) {
                        c.shell("device_config delete ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}")
                    } else {
                        c.shell("device_config put ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY} $originalGate")
                    }
                    log("RESTORE_EXIT=0")
                    val read = c.shell("device_config get ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}").trim()
                    restoredGate = read
                    gateRestored = !RecoveryCore.looksLikeFailure(read) && RecoveryCore.gateRestored(originalGate, read)
                    log("RESTORED_GATE=[$restoredGate]")
                    if (gateRestored) clearPending() else if (errorMessage == null) {
                        errorMessage = "The original pairing-recovery setting could not be verified after restoration. The pending rollback record was kept."
                        log("ERROR=$errorMessage")
                    }
                } catch (t: Throwable) {
                    errorMessage = errorMessage ?: (t.message ?: t.javaClass.simpleName)
                    log("ERROR=$errorMessage")
                }
            }

            captureStage = "readingAfter"
            Thread.sleep(3000)
            var afterText = ""
            try {
                afterText = c.shell("dumpsys OVRRemoteService")
            } catch (t: Throwable) {
                if (errorMessage == null) errorMessage = "Could not read the AFTER dump: ${t.message}"
                log("ERROR=$errorMessage")
            }
            val afterBlock = RecoveryCore.controllerBlock(afterText, side)
            val pairFile = File(reportFile.parentFile, "QuestPro_PAIRING_${reportFile.name.removePrefix("QuestPro_Recovery_Report_").removeSuffix(".txt")}.txt")
            val pairText = if (pairFile.exists()) runCatching { pairFile.readText() }.getOrDefault("") else ""
            val afterFile = File(reportFile.parentFile, "QuestPro_AFTER_${reportFile.name.removePrefix("QuestPro_Recovery_Report_").removeSuffix(".txt")}.txt")
            runCatching { afterFile.writeText(afterText) }
            val after = RecoveryCore.afterCheck(afterBlock, pairText, gateRestored)
            log("CMS_SECURE_PAIR_SUCCESS=${after.pairSuccess}")
            log("KEY_EXCHANGE_SUCCESS=${after.rekeySuccess}")
            log("")
            log("=== AFTER ===")
            log(afterBlock)
            log("AFTER_ACTIVE=${after.active}")
            log("AFTER_CONNECTED=${after.connected}")
            log("AFTER_POSITION=${after.trackingPosition}")
            log("AFTER_RUNNING=${after.running}")
            log("AFTER_SECURITY_REJECTION=${after.securityRejection}")
            log("GATE_RESTORED=${after.gateRestored}")
            val final = if (after.passed) "PASS" else "REVIEW_REQUIRED"
            log("FINAL_RESULT=$final")
            if (errorMessage != null) log("ERROR_DETAIL=$errorMessage")

            outcome = Outcome(final, originalGate, restoredGate, gateRestored, gateError, errorMessage, after)
            step = Step.RESULT
            busy = false
        }
    }

    fun runAgain() {
        step = Step.CHOOSE
        signature = null
        beforeBlock = ""
        overrideText = ""
        outcome = null
        captureStage = ""
        captureRemaining = 0
        error = null
    }

    private fun createReportFiles(): Triple<File, File, File> {
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val base = getApplication<Application>().getExternalFilesDir(null) ?: getApplication<Application>().filesDir
        val dir = File(base, "QuestPro Controller Recovery/Reports/$stamp").apply { mkdirs() }
        return Triple(
            dir,
            File(dir, "QuestPro_Recovery_Report_$stamp.txt"),
            File(dir, "QuestPro_BEFORE_$stamp.txt"),
        )
    }

    private fun savePending(value: PendingGate) {
        pending = value
        prefs.edit().putString("pending", JSONObject().put("serial", value.serial).put("originalGate", value.originalGate).toString()).apply()
    }

    private fun loadPending() {
        pending = runCatching {
            val raw = prefs.getString("pending", null) ?: return@runCatching null
            val o = JSONObject(raw)
            PendingGate(o.getString("serial"), o.getString("originalGate"))
        }.getOrNull()
        if (pending != null) pendingMessage = "Restore the pending value before continuing."
    }

    private fun clearPending() {
        pending = null
        prefs.edit().remove("pending").apply()
    }

    fun restorePending() {
        val p = pending ?: return
        val c = client
        if (c == null || !adbConnected) { pendingMessage = "Connect ADB first."; return }
        if (busy) return
        busy = true
        error = null
        viewModelScope.launch {
            try {
                val read = withContext(Dispatchers.IO) {
                    if (RecoveryCore.isUnsetGateValue(p.originalGate)) {
                        c.shell("device_config delete ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}")
                    } else {
                        c.shell("device_config put ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY} ${p.originalGate}")
                    }
                    c.shell("device_config get ${RecoveryCore.NAMESPACE} ${RecoveryCore.GATE_KEY}").trim()
                }
                if (RecoveryCore.gateRestored(p.originalGate, read)) {
                    clearPending()
                    pendingMessage = "Original pairing-recovery setting restored: [$read]"
                } else {
                    pendingMessage = "Restoration could not be verified (read [$read]). Keep connected and try again."
                }
            } catch (t: Throwable) {
                pendingMessage = "Restore failed: ${t.message ?: t.javaClass.simpleName}"
            }
            busy = false
        }
    }

    override fun onCleared() {
        try { getApplication<Application>().unregisterReceiver(permissionReceiver) } catch (_: Throwable) {}
        try { logcatStream?.close() } catch (_: Throwable) {}
        try { client?.close() } catch (_: Throwable) {}
        super.onCleared()
    }

    companion object {
        const val ACTION_USB_PERMISSION = "local.community.questpro.recovery.USB_PERMISSION"
    }
}
