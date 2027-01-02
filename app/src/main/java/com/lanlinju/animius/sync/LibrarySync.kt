package com.lanlinju.animius.sync

import android.app.Application
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import androidx.room.withTransaction
import com.lanlinju.animius.data.local.database.AnimeDatabase
import com.lanlinju.animius.data.local.entity.EpisodeEntity
import com.lanlinju.animius.data.local.entity.FavouriteEntity
import com.lanlinju.animius.data.local.entity.HistoryEntity
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

private fun AtomicFile.save(data: ByteArray) {
    val out = startWrite()
    try {
        out.write(data)
        finishWrite(out)
    } catch (e: Exception) {
        failWrite(out)
        throw e
    }
}

private class Pairing(app: Application) {
    private val file = AtomicFile(File(app.noBackupFilesDir, "sync-pairing"))
    private val alias = "animius.sync.v1"
    val enabled get() = file.baseFile.exists()
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }
    fun set(code: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        file.save(cipher.iv + cipher.doFinal(code.trim().toByteArray()))
    }
    fun read(): SyncAccount {
        val data = file.readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
        return SyncAccount(String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8))
    }
    fun remove() = file.delete()
}

@Singleton
class LibrarySync @Inject constructor(app: Application, private val db: AnimeDatabase) {
    private val pairing = Pairing(app)
    private val removed = AtomicFile(File(app.noBackupFilesDir, "sync-removals.json"))
    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val mutex = Mutex()
    private var scheduled: Job? = null
    @Volatile private var generation = 0
    val enabled = MutableStateFlow(pairing.enabled)
    val status = MutableStateFlow(if (pairing.enabled) "等待同步" else "未配对")
    val busy = MutableStateFlow(false)

    fun changed() {
        if (!enabled.value) return
        synchronized(this) {
            scheduled?.cancel()
            scheduled = scope.launch { delay(450); sync() }
        }
    }

    fun disconnect() {
        generation++
        enabled.value = false
        status.value = "已断开，手机记录仍保留"
        scope.launch { mutex.withLock { pairing.remove() } }
    }

    fun sync(pair: String? = null) {
        val current = generation
        if (pair == null && !enabled.value) return
        scope.launch {
            mutex.withLock {
                if (current != generation) return@withLock
                busy.value = true
                status.value = "正在同步…"
                try {
                    val account = pair?.let(::SyncAccount) ?: pairing.read()
                    for (extended in listOf(false, true)) {
                        val initial = db.withTransaction { snapshot() }
                        val incoming = account.exchange(initial, extended) { current == generation }
                        if (current != generation) return@withLock
                        // Once paired, keep the legacy channel active even if the second request needs a retry.
                        if (pair != null && !extended) {
                            pairing.set(pair)
                            enabled.value = true
                        }
                        db.withTransaction {
                            val local = snapshot()
                            val merged = local.merge(incoming)
                            if (current == generation && local != merged) apply(local, merged)
                        }
                    }
                    if (current != generation) return@withLock
                    enabled.value = true
                    val now = java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.getDefault()).format(java.util.Date())
                    status.value = "上次同步 $now"
                } catch (e: Exception) {
                    if (current == generation) status.value = when (e) {
                        is SecurityException -> "服务未授权，请检查配对码"
                        is IllegalArgumentException, is java.security.GeneralSecurityException ->
                            "配对码或资料库校验失败，已保留本地数据"
                        else -> "同步失败，已保留本地数据。请检查网络后重试"
                    }
                } finally { busy.value = false }
            }
        }
    }

    private fun removals(): SyncState = if (removed.baseFile.exists())
        Json.decodeFromString<SyncState>(String(removed.readFully(), Charsets.UTF_8)).checked() else SyncState()

    // Called on the Room transaction dispatcher, so a concurrent pull cannot undo a local delete.
    fun rememberDeletion(raw: String, source: String, favorite: Boolean) {
        val id = canonical(raw, source) ?: return
        val marks = removals()
        val now = System.currentTimeMillis()
        val mark = if (favorite) SyncShow(unstar = now) else SyncShow(cleared = now)
        removed.save(Json.encodeToString(marks.merge(SyncState(items = mapOf(id to mark)))).toByteArray())
    }

    internal suspend fun snapshot(): SyncState {
        val result = mutableMapOf<String, SyncShow>()
        for (f in db.favouriteDao().getAllFavourites().first()) {
            val key = canonical(f.detailUrl, f.source) ?: continue
            result[key] = SyncShow(f.title, f.imgUrl, star = f.createdAt)
        }
        for ((h, episodes) in db.historyDao().getHistoryWithEpisodes().first()) {
            val key = canonical(h.detailUrl, h.source) ?: continue
            val progress = episodes.mapNotNull { ep ->
                val id = canonical(ep.episodeUrl, h.source, true) ?: return@mapNotNull null
                if (!belongs(key, id) || ep.lastPosition <= 0) return@mapNotNull null
                id to SyncPosition(ep.name, ep.createdAt, ep.lastPosition, 0)
            }.toMap()
            if (progress.isNotEmpty()) result[key] = (result[key] ?: SyncShow(h.title, h.imgUrl)).copy(episodes = progress)
        }
        return SyncState(items = result).merge(removals()).checked()
    }

    internal suspend fun apply(local: SyncState, state: SyncState) {
        val favorites = db.favouriteDao()
        val histories = db.historyDao()
        val episodes = db.episodeDao()
        val allFavorites = favorites.getAllFavourites().first().associateBy { canonical(it.detailUrl, it.source) }
        val allHistories = histories.getHistoryWithEpisodes().first().associateBy { canonical(it.history.detailUrl, it.history.source) }
        val marks = mutableMapOf<String, SyncShow>()
        for ((key, show) in state.items) {
            if (show.unstar > 0 || show.cleared > 0) marks[key] = SyncShow(unstar = show.unstar, cleared = show.cleared)
            if (local.items[key] == show) continue
            val age = key.startsWith("/detail/")
            val source = requireNotNull(sourceFor(key))
            val fav = allFavorites[key]
            val existing = allHistories[key]
            val detail = existing?.history?.detailUrl ?: fav?.detailUrl ?: if (age) "https://www.agedm.io$key" else key
            val image = show.poster.takeIf { it.startsWith("https://") } ?: ""
            if (show.star > show.unstar) {
                if (fav?.createdAt != show.star) favorites.insertFavourite(FavouriteEntity(
                    title = show.title, detailUrl = fav?.detailUrl ?: detail, imgUrl = image, source = source, createdAt = show.star
                ))
            } else if (fav != null && show.unstar > 0) favorites.deleteFavourite(fav)

            val latest = show.episodes.values.maxOfOrNull { it.at }
            if (latest == null) {
                if (existing != null && show.cleared >= existing.history.updatedAt) histories.deleteHistory(detail)
                continue
            }
            val parent = existing?.history?.historyId ?: histories.insertHistory(HistoryEntity(
                title = show.title, imgUrl = image, detailUrl = detail, source = source, updatedAt = latest
            ))
            if (existing != null && latest != existing.history.updatedAt) histories.updateHistoryDate(detail, latest)
            if (show.cleared > 0) episodes.clearBefore(parent, show.cleared)
            val known = existing?.episodes?.associateBy { canonical(it.episodeUrl, source, true) }.orEmpty()
            for ((path, entry) in show.episodes) {
                val old = known[path]
                if (old != null && old.createdAt == entry.at && old.lastPosition == entry.position) continue
                episodes.insertEpisode(EpisodeEntity(historyId = parent, name = entry.name,
                    episodeUrl = old?.episodeUrl ?: path, lastPosition = entry.position, createdAt = entry.at))
            }
        }
        removed.save(Json.encodeToString(SyncState(items = marks)).toByteArray())
    }
}
