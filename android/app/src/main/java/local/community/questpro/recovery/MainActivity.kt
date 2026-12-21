package local.community.questpro.recovery

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

class MainActivity : ComponentActivity() {
    private val model: RecoveryViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            val dark = isSystemInDarkTheme()
            val colors = if (dark) darkColorScheme(primary = Color(0xFF79A5FF)) else lightColorScheme(primary = Color(0xFF2457CA))
            MaterialTheme(colorScheme = colors) { RecoveryApp(model) }
        }
    }

    override fun onResume() {
        super.onResume()
        model.onHostResume()
    }
}

@Composable
private fun RecoveryApp(model: RecoveryViewModel) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Surface(color = MaterialTheme.colorScheme.primary) {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Text("Quest Pro Controller Recovery", color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text("Android USB-host companion · no desktop required", color = Color.White.copy(alpha = 0.78f), fontSize = 12.sp)
            }
        }
        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            StepLine(model.step)
            model.error?.let { ErrorCard(it) }
            when (model.step) {
                Step.CONNECT -> ConnectScreen(model)
                Step.CONSENT -> ConsentScreen(model)
                Step.CHOOSE -> ChooseScreen(model)
                Step.DIAGNOSIS -> DiagnosisScreen(model)
                Step.READY -> ReadyScreen(model)
                Step.CAPTURING -> CapturingScreen(model)
                Step.RESULT -> ResultScreen(model)
            }
        }
    }
}

private val stepNames = listOf("Connect", "Prepare", "Capture", "Result")

private fun stepNumber(step: Step): Int = when (step) {
    Step.CONNECT -> 0
    Step.CONSENT, Step.CHOOSE, Step.DIAGNOSIS, Step.READY -> 1
    Step.CAPTURING -> 2
    Step.RESULT -> 3
}

@Composable
private fun StepLine(step: Step) {
    val current = stepNumber(step)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        stepNames.forEachIndexed { i, name ->
            Text(
                (if (i < current) "✓ " else "${i + 1} ") + name,
                color = if (i == current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                fontWeight = if (i == current) FontWeight.Bold else FontWeight.Normal,
                fontSize = 12.sp,
            )
        }
    }
}

@Composable
private fun ErrorCard(text: String) {
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer)) {
        Text("Something went wrong\n$text", modifier = Modifier.padding(14.dp), color = MaterialTheme.colorScheme.onErrorContainer)
    }
}

@Composable
private fun InfoCard(title: String, text: String, warning: Boolean = false) {
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, fontWeight = FontWeight.Bold, color = if (warning) Color(0xFFB36A00) else MaterialTheme.colorScheme.primary)
            Text(text, fontSize = 13.sp)
        }
    }
}

@Composable
private fun Bullet(title: String, text: String) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(text, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun ConnectScreen(model: RecoveryViewModel) {
    Text("Connect your Quest", fontSize = 25.sp, fontWeight = FontWeight.Bold)
    Text(
        "This phone acts as an ADB USB host. Connect the Quest with a USB-C OTG adapter; the headset will prompt to approve this phone's debugging key.",
        fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    model.pending?.let { p ->
        InfoCard(
            "Interrupted recovery needs attention",
            "A previous run kept the original gate [${p.originalGate}]. Restore it before continuing.",
            warning = true,
        )
        Button(onClick = { model.restorePending() }, enabled = model.adbConnected && !model.busy) {
            Text("Restore original value")
        }
    }
    if (model.pendingMessage.isNotBlank()) Text(model.pendingMessage, fontSize = 12.sp)
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("USB host status", fontWeight = FontWeight.Bold)
            Text(model.status, fontSize = 13.sp)
            if (model.deviceLabel.isNotBlank()) Text("USB ${model.deviceLabel}", fontSize = 11.sp, fontFamily = FontFamily.Monospace)
            OutlinedButton(onClick = { model.scanUsb() }, enabled = !model.connecting) {
                if (model.connecting) Text("Connecting…") else Text("Scan USB / Authorize")
            }
        }
    }
    InfoCard(
        "Requirements",
        "Android phone with USB-C OTG host support, USB debugging enabled on the Quest, and the Quest unlocked. No root is needed on the phone. The phone talks to the headset exactly like the desktop ADB app.",
    )
    InfoCard(
        "Horizon OS v2.10 allowlist",
        "If the gate write fails with a SecurityException, that build enforces the DeviceConfig allowlist. The app shows the error and safely restores the original value. See upstream issue #3.",
        warning = true,
    )
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        Button(onClick = { model.toConsent() }, enabled = model.adbConnected && model.pending == null && !model.busy) {
            Text("Continue")
        }
    }
}

@Composable
private fun ConsentScreen(model: RecoveryViewModel) {
    Text("Before you begin", fontSize = 25.sp, fontWeight = FontWeight.Bold)
    Text("This is a community workaround. It temporarily changes one headset setting and restores it automatically.", fontSize = 13.sp)
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Bullet("1 · BEFORE snapshot", "Read dumpsys OVRRemoteService for the selected controller.")
            Bullet("2 · Signature check", "Expect SECURITY_REJECTION + Blocked + TrackingStatus: NONE. If absent, the upstream override requires RECOVER.")
            Bullet("3 · Temporary gate", "Record the exact original DeviceConfig value, then put true.")
            Bullet("4 · Pairing capture", "Capture 60 seconds of logcat while you start pairing in the Meta Horizon phone app.")
            Bullet("5 · Restore and report", "Put the original value back, read it back, save AFTER and a report.")
        }
    }
    InfoCard("No firmware is flashed", "Only the temporary DeviceConfig value changes. Keep the USB connection and the headset awake during the capture. Do not interrupt an official controller update.")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        OutlinedButton(onClick = { model.backToConnect() }) { Text("Back") }
        Button(onClick = { model.toChoose() }) { Text("I understand — choose controller") }
    }
}

@Composable
private fun ChooseScreen(model: RecoveryViewModel) {
    Text("Which controller is failing?", fontSize = 25.sp, fontWeight = FontWeight.Bold)
    Text("Only choose a side. This does not unpair the other controller.", fontSize = 13.sp)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        for (s in listOf("Left", "Right")) {
            val selected = model.side == s
            Button(
                onClick = { model.selectSide(s) },
                modifier = Modifier.weight(1f),
                colors = if (selected) ButtonDefaults.buttonColors() else ButtonDefaults.outlinedButtonColors(),
            ) {
                Column(Modifier.padding(vertical = 8.dp)) {
                    Text(s, fontWeight = FontWeight.Bold, fontSize = 19.sp)
                    Text(if (s == "Left") "Menu + Y" else "Meta/Oculus + B", fontSize = 11.sp)
                }
            }
        }
    }
    InfoCard(
        if (model.side == "Left") "Left Touch Pro selected" else "Right Touch Pro selected",
        if (model.side == "Left") "Hold Menu + Y on the LEFT controller until its LED pulses." else "Hold Meta/Oculus + B on the RIGHT controller until its LED pulses.",
    )
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        OutlinedButton(onClick = { model.backToConsent() }, enabled = !model.busy) { Text("Back") }
        Button(onClick = { model.takeSnapshot() }, enabled = !model.busy) { Text(if (model.busy) "Reading…" else "Take BEFORE snapshot") }
    }
}

@Composable
private fun DiagnosisScreen(model: RecoveryViewModel) {
    Text("Diagnostic snapshot · ${model.side} Touch Pro", fontSize = 22.sp, fontWeight = FontWeight.Bold)
    if (model.busy || model.signature == null) {
        Text("Reading dumpsys OVRRemoteService…", modifier = Modifier.padding(vertical = 30.dp))
        return
    }
    val sig = model.signature!!
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Evidence for the known failure signature", fontWeight = FontWeight.Bold)
            Evidence(sig.securityRejection, "SECURITY_REJECTION")
            Evidence(sig.blocked, "Blocked controller")
            Evidence(sig.trackingNone, "TrackingStatus: NONE")
        }
    }
    if (sig.matched) {
        InfoCard("Validated failure signature detected", "All three expected signals are present.")
    } else {
        InfoCard(
            "The exact failure signature was not found",
            "You may still continue by typing RECOVER. This is the upstream override; it is not a recommendation.",
            warning = true,
        )
        OutlinedTextField(
            value = model.overrideText,
            onValueChange = { model.setOverride(it) },
            label = { Text("Type RECOVER to override") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
    }
    model.reportDir?.let { Text("Report folder: $it", fontSize = 10.sp, fontFamily = FontFamily.Monospace) }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        OutlinedButton(onClick = { model.backToChoose() }) { Text("Back") }
        Button(
            onClick = { model.continueFromDiagnosis() },
            enabled = sig.matched || model.overrideText.trim().uppercase() == "RECOVER",
        ) { Text(if (sig.matched) "Continue to recovery" else "Continue anyway") }
    }
}

@Composable
private fun Evidence(found: Boolean, name: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(if (found) "⚠" else "○", color = if (found) Color(0xFFB36A00) else MaterialTheme.colorScheme.onSurfaceVariant)
        Text(name, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.weight(1f))
        Text(if (found) "FOUND" else "not found", fontSize = 11.sp)
    }
}

@Composable
private fun ReadyScreen(model: RecoveryViewModel) {
    Text("Ready to capture", fontSize = 25.sp, fontWeight = FontWeight.Bold)
    Text("Click the button below, then immediately start pairing in the Meta Horizon phone app. The gate is restored when the timer ends.", fontSize = 13.sp)
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Bullet("1 · Prepare the controller", if (model.side == "Right") "Hold Meta/Oculus + B on the right controller until its LED pulses." else "Hold Menu + Y on the left controller until its LED pulses.")
            Bullet("2 · Get the phone app ready", "Meta Horizon → Menu → Devices → headset → Headset settings → Controllers. Do not tap Pair new controller yet.")
            Bullet("3 · Start the capture here", "The app reads the original value, sets the gate true, clears logcat and starts recording.")
            Bullet("4 · Start pairing in the phone app", "When the countdown appears, tap Pair new controller, choose ${model.side}, and follow the LED prompt.")
        }
    }
    Card {
        Column(Modifier.padding(14.dp)) {
            Text("Pairing capture window", fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(6.dp))
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { model.changeWindowSeconds(model.windowSeconds - 15) }) { Text("−15") }
                Text("${model.windowSeconds} seconds", fontWeight = FontWeight.Bold)
                OutlinedButton(onClick = { model.changeWindowSeconds(model.windowSeconds + 15) }) { Text("+15") }
            }
        }
    }
    InfoCard("Keep the app open", "Closing or leaving the app during capture may interrupt restoration. Do not unplug the USB-C OTG connection.")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        OutlinedButton(onClick = { model.backToDiagnosis() }) { Text("Back") }
        Button(onClick = { model.startRecovery() }) { Text("Enable gate & start capture") }
    }
}

@Composable
private fun CapturingScreen(model: RecoveryViewModel) {
    val active = model.captureStage == "capturing"
    Text(if (active) "CAPTURE IS RUNNING NOW" else "Recovery in progress", fontSize = 24.sp, fontWeight = FontWeight.Bold)
    Card {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (active) {
                Text(
                    "%d:%02d".format(model.captureRemaining / 60, model.captureRemaining % 60),
                    fontSize = 46.sp,
                    fontWeight = FontWeight.Bold,
                    fontFamily = FontFamily.Monospace,
                )
                Text("Start pairing in the Meta Horizon phone app now.", fontWeight = FontWeight.Bold)
                Text(if (model.side == "Right") "Hold Meta/Oculus + B on the right controller until the LED pulses." else "Hold Menu + Y on the left controller until the LED pulses.")
                Text("If Meta offers a controller update, let it finish.", fontSize = 12.sp)
            } else {
                Text("Working automatically — do not disconnect or leave this app.")
            }
            Text(stageText(model.captureStage), fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    if (active) InfoCard("Pair now", "The gate is enabled and logcat is recording. Start the pairing in the phone app immediately.")
}

private fun stageText(stage: String): String = when (stage) {
    "readingGate" -> "Reading the original DeviceConfig value."
    "enablingGate" -> "Temporarily enabling the pairing-recovery gate."
    "capturing" -> "Logcat is recording the pairing exchange on the headset."
    "restoringGate" -> "Restoring and verifying the original DeviceConfig value."
    "readingAfter" -> "Reading the updated controller state."
    else -> "Writing the report."
}

@Composable
private fun ResultScreen(model: RecoveryViewModel) {
    val o = model.outcome ?: return
    val pass = o.finalResult == "PASS"
    Text(if (pass) "Recovery PASS" else "Review required", fontSize = 25.sp, fontWeight = FontWeight.Bold)
    Text(if (pass) "Every PASS check and the DeviceConfig restore were verified." else "Not every PASS check was met. Keep the files for review.", fontSize = 13.sp)
    o.gateError?.let { InfoCard("Horizon rejected the pairing-recovery gate", it, warning = true) }
    o.errorMessage?.let { InfoCard("Recovery note", it, warning = true) }
    Card {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("What the evidence says", fontWeight = FontWeight.Bold)
            Check(o.after.pairSuccess || o.after.rekeySuccess, "Pairing / key exchange succeeded")
            Check(o.after.active, "Controller is Active")
            Check(o.after.connected, "Controller is connected")
            Check(o.after.trackingPosition, "TrackingStatus: POSITION")
            Check(o.after.running, "Current state: Running")
            Check(!o.after.securityRejection, "No SECURITY_REJECTION in AFTER")
            Check(o.after.gateRestored, "Original gate restored [${o.originalGate}] → [${o.restoredGate}]")
        }
    }
    model.reportDir?.let { Text("Reports: $it", fontSize = 10.sp, fontFamily = FontFamily.Monospace) }
    InfoCard("Next", "If the controller is Active and tracking, leave it connected and do not unpair it. If Horizon offers a controller update, let it finish. Share logs privately: they can contain identifiers.")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        OutlinedButton(onClick = { model.backToConnect() }) { Text("Connection") }
        Button(onClick = { model.runAgain() }) { Text("Run again") }
    }
}

@Composable
private fun Check(ok: Boolean, text: String) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(if (ok) "✓" else "✕", color = if (ok) Color(0xFF11865A) else MaterialTheme.colorScheme.error, fontWeight = FontWeight.Bold)
        Text(text, fontSize = 13.sp)
    }
}
