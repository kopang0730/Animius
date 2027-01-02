package com.lanlinju.animius.sync

import android.app.Application
import androidx.room.Room
import androidx.room.withTransaction
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.lanlinju.animius.data.local.database.AnimeDatabase
import com.lanlinju.animius.data.repository.RoomRepositoryImpl
import java.io.File
import java.util.UUID
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SyncRoomTest {
    @Test fun resumeAndDeleteWithoutChangingOtherTitles() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<Application>()
        val dir = File(context.cacheDir, UUID.randomUUID().toString()).apply { mkdirs() }
        val isolated = object : Application() { override fun getNoBackupFilesDir(): File = dir }
        val db = Room.inMemoryDatabaseBuilder(context, AnimeDatabase::class.java).build()
        try {
            val sync = LibrarySync(isolated, db)
            val repo = RoomRepositoryImpl(db, sync)
            val key = "/voddetail/Test1/"
            val ep = "/vodplay/Test1/2/5/"
            val data = SyncState(items = mapOf(
                key to SyncShow("Test", star = 100, episodes = mapOf(ep to SyncPosition("第05集", 110, 128450, 900000))),
                "/detail/123" to SyncShow("AGE", star = 120)
            ))
            suspend fun pull() = db.withTransaction {
                val local = sync.snapshot()
                sync.apply(local, local.merge(data))
            }
            pull()
            assertEquals(2, repo.getFavourites().first().size)
            assertEquals(128450L, repo.getEpisode(ep).first()!!.lastPlayPosition)
            assertEquals("第05集", repo.getHistories().first().single().lastEpisodeName)
            repo.addEpisode(repo.getEpisode(ep).first()!!.copy(lastPlayPosition = 61234))
            pull()
            assertEquals(61234L, repo.getEpisodes(key).first().first().lastPlayPosition)
            repo.removeFavourite(key)
            repo.deleteHistory(key)
            pull()
            assertTrue(repo.getHistories().first().isEmpty())
            assertEquals("AGE", repo.getFavourites().first().single().title)
            val extra = mapOf("/GV12/" to "/playGV12-2-7/", "/anime/12" to "/watch/Ab_7",
                "/anime/mal/12" to "/anime/mal/12/episode/%E7%AC%AC01%E9%9B%86(%E6%9A%82%E7%B9%81)")
            val added = SyncState(items = extra.mapValues { (path, id) ->
                SyncShow(sourceFor(path)!!, star = 200, episodes = mapOf(id to SyncPosition("07", 220, 93500, 0)))
            })
            db.withTransaction { sync.apply(sync.snapshot(), sync.snapshot().merge(added)) }
            assertEquals(added, sync.snapshot().partition(true))
            for ((path, id) in extra) {
                assertEquals(93500L, repo.getEpisode(id).first()!!.lastPlayPosition)
                repo.removeFavourite(path)
                repo.deleteHistory(path)
            }
            val deleted = sync.snapshot().merge(added).partition(true)
            assertEquals(3, deleted.items.size)
            assertTrue(deleted.items.values.all { it.star == 0L && it.episodes.isEmpty() && it.cleared > 0 })
        } finally {
            db.close()
            dir.deleteRecursively()
        }
        Unit
    }
}
