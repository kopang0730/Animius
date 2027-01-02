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

    @Test fun extendedSitesRemainSeparateAndScoped() {
        val sites = mapOf("/GV12/" to "/playGV12-2-3/", "/anime/12" to "/watch/a_3",
            "/anime/mal/12" to "/anime/mal/12/episode/03")
        val extra = SyncState(items = sites.mapValues { (path, episode) ->
            val mode = requireNotNull(sourceFor(path))
            assertEquals(path, canonical(path, mode))
            assertEquals(episode, canonical(episode, mode, true))
            SyncShow("番剧", star = 10, episodes = mapOf(episode to SyncPosition("03", 22, 60000, 0)))
        }).checked()
        assertEquals(state, state.merge(extra).partition(false))
        assertEquals(extra, account.open(account.seal(state.merge(extra).partition(true))))
        assertFalse(belongs("/GV12/", "/playGV123-2-3/"))
        assertFalse(belongs("/anime/12", "/watch/../login"))
        assertFalse(belongs("/anime/mal/12", "/anime/mal/13/episode/03"))
        assertFalse(belongs("/anime/mal/12", "/anime/mal/12/episode/.."))
        assertFalse(belongs("/anime/mal/12", "/anime/mal/12/episode/01%2Fbad"))
        val encoded = "/anime/mal/12/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)"
        assertEquals(encoded, canonical(encoded, "Sorani", true))
        assertEquals("第01集(暂繁)", soraniLabel(encoded))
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
