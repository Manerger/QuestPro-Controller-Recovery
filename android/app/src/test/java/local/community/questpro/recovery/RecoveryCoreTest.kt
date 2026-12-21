package local.community.questpro.recovery

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RecoveryCoreTest {
    private val before = listOf(
        "noise",
        "Paired device: AAAA Type: Right",
        "  Status: Blocked",
        "  ExternalStatus: BLOCKED",
        "  TrackingStatus: NONE",
        "  Current state: KeyExchangeInitiated",
        "  SECURITY_REJECTION",
        "Paired device: BBBB Type: Left",
        "  Status: Active",
        "Paired device: CCCC Type: Right",
    ).joinToString("\r\n")

    private val goodAfter = listOf(
        "Paired device: AAAA Type: Right",
        "  Status: Active",
        "  ExternalStatus: CONNECTED_ACTIVE",
        "  TrackingStatus: POSITION",
        "  Current state: Running",
    ).joinToString("\n")

    @Test fun blockExtractionStopsAtOtherSide() {
        val right = RecoveryCore.controllerBlock(before, "Right")
        assertTrue(right.contains("AAAA"))
        assertFalse(right.contains("BBBB"))
        assertFalse(right.contains("CCCC"))
        assertTrue(RecoveryCore.controllerBlock(before, "Left").contains("BBBB"))
        assertEquals("", RecoveryCore.controllerBlock("nothing", "Right"))
    }

    @Test fun signatureNeedsAllThreeFlags() {
        val sig = RecoveryCore.signature(RecoveryCore.controllerBlock(before, "Right"))
        assertTrue(sig.matched)
        assertFalse(RecoveryCore.signature("Status: Blocked\nTrackingStatus: NONE").matched)
    }

    @Test fun afterCheckPassesOnlyCompleteEvidence() {
        assertTrue(RecoveryCore.afterCheck(goodAfter, "cms_secure_pair_success", true).passed)
        assertTrue(RecoveryCore.afterCheck(goodAfter, "KeyExchange succeeded for right controller", true).passed)
        assertFalse(RecoveryCore.afterCheck(goodAfter, "cms_secure_pair_success", false).passed)
        assertFalse(RecoveryCore.afterCheck(goodAfter.replace("TrackingStatus: POSITION", "TrackingStatus: NONE"), "cms_secure_pair_success", true).passed)
        assertFalse(RecoveryCore.afterCheck(goodAfter + "\nSECURITY_REJECTION", "cms_secure_pair_success", true).passed)
    }

    @Test fun negativeSuccessSubstringDoesNotPass() {
        assertFalse(RecoveryCore.pairingSucceeded("Successfully paired?: false"))
        assertTrue(RecoveryCore.pairingSucceeded("Successfully paired?: true"))
        assertTrue(RecoveryCore.pairingSucceeded("cms_secure_pair_success"))
    }

    @Test fun gatePlanningAndRestoreVerification() {
        assertTrue(RecoveryCore.isUnsetGateValue("null"))
        assertTrue(RecoveryCore.isUnsetGateValue(""))
        assertTrue(RecoveryCore.gateRestored("null", "null"))
        assertTrue(RecoveryCore.gateRestored("", "null"))
        assertTrue(RecoveryCore.gateRestored("false", "false"))
        assertFalse(RecoveryCore.gateRestored("false", "true"))
    }

    @Test fun allowlistExceptionHasClearMessage() {
        val m = RecoveryCore.gateRejectionMessage("SecurityException: Permission denial; allowlist")
        assertNotNull(m)
        assertTrue(m!!.contains("Horizon OS rejected"))
        assertTrue(RecoveryCore.looksLikeFailure("SecurityException"))
    }

    @Test fun otaAndRekeyEvidenceAreRecognised() {
        assertTrue(RecoveryCore.keyExchangeSucceeded("Peer cert valid?: true; KeyExchange succeeded"))
        assertFalse(RecoveryCore.keyExchangeSucceeded("Peer cert valid?: false; KeyExchange failure"))
    }
}
