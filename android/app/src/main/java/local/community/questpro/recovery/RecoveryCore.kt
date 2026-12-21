package local.community.questpro.recovery

import kotlin.math.min

object RecoveryCore {
    const val NAMESPACE = "oculus_shared_os_services"
    const val GATE_KEY = "oculus_mobile_bypass_permissive_pairing"

    data class Signature(
        val securityRejection: Boolean,
        val blocked: Boolean,
        val trackingNone: Boolean,
    ) {
        val matched: Boolean get() = securityRejection && blocked && trackingNone
    }

    data class After(
        val pairSuccess: Boolean,
        val active: Boolean,
        val connected: Boolean,
        val trackingPosition: Boolean,
        val running: Boolean,
        val securityRejection: Boolean,
        val gateRestored: Boolean,
        val rekeySuccess: Boolean,
    ) {
        val passed: Boolean
            get() = (pairSuccess || rekeySuccess) && active && connected &&
                trackingPosition && running && !securityRejection && gateRestored
    }

    private fun matches(pattern: String, text: String): Boolean =
        Regex(pattern, RegexOption.IGNORE_CASE).containsMatchIn(text)

    fun lines(text: String): List<String> =
        text.replace("\r\n", "\n").replace('\r', '\n').split('\n')

    /** Extract the selected controller block. Mirrors the upstream start/stop/150-line rules. */
    fun controllerBlock(text: String, side: String): String {
        val all = lines(text)
        val sidePattern = "Paired device: .*Type:\\s+${Regex.escape(side)}"
        val start = all.indexOfFirst { matches(sidePattern, it) }
        if (start < 0) return ""
        val out = mutableListOf<String>()
        val limit = min(all.size, start + 150)
        for (i in start until limit) {
            val line = all[i]
            if (i > start &&
                matches("Paired device: .*Type:\\s+(Left|Right)", line) &&
                !matches("Type:\\s+${Regex.escape(side)}", line)
            ) break
            out += line
        }
        return out.joinToString("\n")
    }

    fun signature(block: String) = Signature(
        securityRejection = matches("SECURITY_REJECTION", block),
        blocked = matches("Status:\\s*Blocked|ExternalStatus:\\s*BLOCKED", block),
        trackingNone = matches("TrackingStatus:\\s*NONE", block),
    )

    fun pairingSucceeded(log: String): Boolean {
        if (matches("cms_secure_pair_success", log) || matches("Secure pairing result:\\s*true\\b", log)) return true
        return lines(log).any {
            matches("Successfully paired", it) && !matches("Successfully paired\\?\\s*:\\s*false", it)
        }
    }

    fun keyExchangeSucceeded(log: String): Boolean =
        matches("KeyExchange succeeded", log) || matches("Peer cert valid\\?:\\s*true", log)

    fun afterCheck(block: String, pairLog: String, gateRestored: Boolean) = After(
        pairSuccess = pairingSucceeded(pairLog),
        active = matches("Status:\\s*Active", block),
        connected = matches("ExternalStatus:\\s*CONNECTED_(ACTIVE|INACTIVE)", block),
        trackingPosition = matches("TrackingStatus:\\s*POSITION", block),
        running = matches("Current state:\\s*Running", block),
        securityRejection = matches("SECURITY_REJECTION", block),
        gateRestored = gateRestored,
        rekeySuccess = keyExchangeSucceeded(pairLog),
    )

    fun isUnsetGateValue(value: String): Boolean {
        val v = value.trim()
        return v.isEmpty() || v.equals("null", ignoreCase = true)
    }

    fun gateRestored(original: String, restored: String): Boolean =
        if (isUnsetGateValue(original)) isUnsetGateValue(restored) else original.trim() == restored.trim()

    fun gateRejectionMessage(text: String): String? {
        val lower = text.lowercase()
        if ("securityexception" in lower || "permission denial" in lower ||
            "permission denied" in lower || "allowlist" in lower
        ) {
            return "Horizon OS rejected the pairing-recovery setting. Your build likely enforces the DeviceConfig allowlist (upstream issue #3). The original setting was restored; no firmware was changed."
        }
        return null
    }

    fun looksLikeFailure(text: String): Boolean {
        val lower = text.lowercase()
        return "securityexception" in lower || "permission denial" in lower ||
            "permission denied" in lower || "allowlist" in lower ||
            "unknown command" in lower || "unknown service" in lower ||
            "can't find service" in lower || "exception:" in lower
    }
}
