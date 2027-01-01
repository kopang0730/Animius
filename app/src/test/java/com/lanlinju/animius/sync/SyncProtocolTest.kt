package com.lanlinju.animius.sync

import java.util.Base64
import org.junit.Assert.*
import org.junit.Test

class SyncProtocolTest {
    private val key = "/voddetail/X/"
    private val ep = "/vodplay/X/2/5/"
    private val account = SyncAccount("animius1:example.org:" + Base64.getEncoder().encodeToString(ByteArray(32)))
    private val state = SyncState(items = mapOf(key to SyncShow("测试", star = 10,
        episodes = mapOf(ep to SyncPosition("第05集", 20, 128450, 800000)))))

    @Test fun exactSourceAndEpisode() {
        assertEquals("/detail/123", canonical("http://www.agedm.io/detail/123", "Agedm"))
        assertEquals(ep, canonical("vodplay/X/2/5", "Silisili", true))
        assertNull(canonical("/detail/123", "Silisili"))
        assertFalse(belongs("/voddetail/Y/", ep))
        assertEquals("02:08", playTime(128450))
    }

    @Test fun newerRewindAndDeleteWin() {
        val rewind = SyncState(items = mapOf(key to SyncShow("测试", unstar = 11,
            episodes = mapOf(ep to SyncPosition("第05集", 21, 61234, 0)))))
        val result = state.merge(rewind)
        assertEquals(result, rewind.merge(state))
        assertEquals(0L, result.items.getValue(key).star)
        assertEquals(61234L, result.items.getValue(key).episodes.getValue(ep).position)
        assertEquals(800000L, result.items.getValue(key).episodes.getValue(ep).duration)
        val clear = result.merge(SyncState(items = mapOf(key to SyncShow(cleared = 22))))
        assertEquals(clear, clear.merge(state))
        assertTrue(clear.items.getValue(key).episodes.isEmpty())
    }

    @Test fun roundTripAndRejectCorruption() {
        val bytes = account.seal(state)
        assertEquals(state, account.open(bytes))
        bytes[bytes.lastIndex] = 0
        bytes[0] = (bytes[0].toInt() xor 1).toByte()
        assertTrue(runCatching { account.open(bytes) }.isFailure)
    }
}
