package com.lanlinju.animius.sync

import com.lanlinju.animius.data.remote.parse.SiteSource
import com.lanlinju.animius.util.SourceMode
import org.junit.Assert.assertEquals
import org.junit.Test

class SiteSourceTest {
    @Test fun detailUsesExactEpisodesOnly() {
        val x = SiteSource(SourceMode.AnimeX).parseDetail("/anime/50",
            """<h1>Test</h1><a class="ep-btn" href="/watch/Ab_4">04</a>
            <a class="ep-btn" href="https://example.com/watch/Ab_4">bad</a>""")
        assertEquals("/watch/Ab_4", x.episodes.single().url)
        val s = SiteSource(SourceMode.Sorani).parseDetail("/anime/mal/50",
            """<h1>Test</h1><a href="/anime/mal/50/episode/04"></a>
            <a href="/anime/mal/51/episode/04"></a>""")
        assertEquals("第04集", s.episodes.single().name)
    }
}
