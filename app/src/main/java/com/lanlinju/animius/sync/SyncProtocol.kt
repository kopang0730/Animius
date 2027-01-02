package com.lanlinju.animius.sync

import java.net.URI
import java.net.URL
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.HttpsURLConnection
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
data class SyncPosition(val name: String, val at: Long, val position: Long, val duration: Long)

@Serializable
data class SyncShow(
    val title: String = "", val poster: String = "",
    val star: Long = 0, val unstar: Long = 0, val cleared: Long = 0,
    val episodes: Map<String, SyncPosition> = emptyMap()
) {
    private fun changed() = maxOf(star, episodes.values.maxOfOrNull { it.at } ?: 0)

    fun merge(other: SyncShow): SyncShow {
        val latest = maxOf(this, other, compareBy({ it.changed() }, { it.title }, { it.poster }))
        val removed = maxOf(unstar, other.unstar)
        val fav = maxOf(star, other.star).takeIf { it > removed } ?: 0
        val clear = maxOf(cleared, other.cleared)
        val progress = episodes.toMutableMap()
        other.episodes.forEach { (id, b) ->
            val a = progress[id]
            progress[id] = if (a == null) b else {
                val last = maxOf(a, b, compareBy({ it.at }, { it.position }, { it.duration }, { it.name }))
                if (last.duration == 0L) last.copy(duration = maxOf(a.duration, b.duration)) else last
            }
        }
        val kept = progress.filterValues { it.at > clear }
        val info = if (fav == 0L && kept.isEmpty()) SyncShow() else latest
        return info.copy(star = fav, unstar = removed, cleared = clear, episodes = kept)
    }
}

fun playTime(ms: Long): String = "%02d:%02d".format(ms / 60000, ms / 1000 % 60)

private val siliDetail = Regex("/voddetail/[a-zA-Z0-9_-]+/")
private val ageDetail = Regex("/detail/[0-9]+")
private val siliPlay = Regex("/vodplay/[a-zA-Z0-9_-]+/[0-9]+/[0-9]+/")
private val agePlay = Regex("/play/[0-9]+/[0-9]+/[0-9]+")

private val giriDetail = Regex("/GV[0-9]+/")
private val giriPlay = Regex("/playGV[0-9]+-[0-9]+-[0-9]+/")
private val animeXDetail = Regex("/anime/[0-9]+")
private val animeXPlay = Regex("/watch/[a-zA-Z0-9_-]+")
private val soraniDetail = Regex("/anime/mal/[0-9]+")
private val soraniPlay = Regex("/anime/mal/[0-9]+/episode/[a-zA-Z0-9_%()-][a-zA-Z0-9_.%()-]*")
private val soraniTitle = Regex("[A-Za-z0-9_()（）一-鿿-][A-Za-z0-9_(). （）一-鿿-]*")

fun soraniLabel(key: String): String? {
    if (!soraniPlay.matches(key)) return null
    val label = runCatching { URI(key).path.removePrefix(key.substringBeforeLast('/') + "/") }.getOrNull() ?: return null
    if (!soraniTitle.matches(label)) return null
    return if (label.startsWith("第")) label else "第" + label + "集"
}

fun sourceFor(path: String): String? = when {
    siliDetail.matches(path) -> "Silisili"
    ageDetail.matches(path) -> "Agedm"
    giriDetail.matches(path) -> "Girigiri"
    animeXDetail.matches(path) -> "AnimeX"
    soraniDetail.matches(path) -> "Sorani"
    else -> null
}

// Android AGE detail links may be absolute. The portable ID only contains a validated source path.
fun canonical(raw: String, source: String, episode: Boolean = false): String? {
    val path = runCatching { if (source == "Sorani") URI(raw).rawPath else URI(raw).path }.getOrNull()?.let { "/" + it.trim('/') } ?: return null
    return when (source) {
        "Silisili" -> "$path/".takeIf { (if (episode) siliPlay else siliDetail).matches(it) }
        "Agedm" -> path.takeIf { (if (episode) agePlay else ageDetail).matches(it) }
        "Girigiri" -> "$path/".takeIf { (if (episode) giriPlay else giriDetail).matches(it) }
        "AnimeX" -> path.takeIf { (if (episode) animeXPlay else animeXDetail).matches(it) }
        "Sorani" -> path.takeIf { if (episode) soraniLabel(it) != null else soraniDetail.matches(it) }
        else -> null
    }
}

fun belongs(show: String, episode: String): Boolean {
    val id = show.trimEnd('/').substringAfterLast('/')
    return when (sourceFor(show)) {
        "Agedm" -> episode.startsWith("/play/$id/") && agePlay.matches(episode)
        "Silisili" -> episode.startsWith("/vodplay/$id/") && siliPlay.matches(episode)
        "Girigiri" -> episode.startsWith("/play$id-") && giriPlay.matches(episode)
        "AnimeX" -> animeXPlay.matches(episode)
        "Sorani" -> episode.startsWith("$show/episode/") && soraniLabel(episode) != null
        else -> false
    }
}

@Serializable
data class SyncState(val version: Int = 1, val items: Map<String, SyncShow> = emptyMap()) {
    fun merge(other: SyncState): SyncState {
        val merged = items.toMutableMap()
        other.items.forEach { (key, value) -> merged[key] = merged[key]?.merge(value) ?: value }
        return SyncState(items = merged)
    }
    fun partition(extended: Boolean) = copy(items = items.filterKeys {
        extended != (siliDetail.matches(it) || ageDetail.matches(it))
    })

    fun checked(): SyncState {
        require(version == 1)
        for ((path, item) in items) {
            require(path.length < 200 && sourceFor(path) != null)
            require(item.title.length <= 1000 && item.poster.length <= 4096)
            require(minOf(item.star, item.unstar, item.cleared) >= 0)
            item.episodes.forEach { (key, ep) ->
                require(key.length < 256 && belongs(path, key))
                require(ep.name.length <= 512 && ep.at > 0 && ep.position in 0..864000000L && ep.duration in 0..864000000L)
            }
        }
        return this
    }
}

private val wire = Json { encodeDefaults = true }
private const val LIMIT = 1_500_000
private fun ByteArray.sha256Hex() = MessageDigest.getInstance("SHA-256").digest(this)
    .joinToString("") { "%02x".format(it) }

class SyncAccount(code: String) {
    val host: String
    private val key: ByteArray
    private val token: String
    init {
        val parts = code.trim().split(":")
        require(parts.size == 3 && parts[0] == "animius1")
        host = parts[1]
        require(host.length < 254 && Regex("""([a-z0-9-]+\.)+[a-z]+""").matches(host))
        key = Base64.getDecoder().decode(parts[2])
        require(key.size == 32)
        token = ("animius-auth-v1".toByteArray() + key).sha256Hex()
    }

    fun seal(state: SyncState): ByteArray {
        val data = wire.encodeToString(state.checked()).toByteArray()
        require(data.size + 28 <= LIMIT)
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
        return iv + cipher.doFinal(data)
    }
    fun open(data: ByteArray): SyncState {
        require(data.size in 28..LIMIT)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, data, 0, 12))
        return wire.decodeFromString<SyncState>(String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8)).checked()
    }

    private fun connection(extended: Boolean): HttpsURLConnection =
        (URL("https://$host/v1/${if (extended) "extended" else "library"}").openConnection() as HttpsURLConnection).apply {
            connectTimeout = 12000
            readTimeout = 15000
            useCaches = false
            instanceFollowRedirects = false
            setRequestProperty("Authorization", "Bearer $token")
        }

    fun exchange(state: SyncState, extended: Boolean, active: () -> Boolean = { true }): SyncState {
        val local = state.checked().partition(extended)
        repeat(3) {
            check(active())
            val get = connection(extended)
            val revision: String
            val remote: SyncState
            try {
                if (get.responseCode == 401) throw SecurityException()
                check(get.responseCode == 200)
                revision = get.getHeaderField("ETag") ?: error("ETag")
                check(Regex("\"[0-9]{1,15}\"").matches(revision))
                val bytes = get.inputStream.use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        require(output.size() + n <= LIMIT)
                        output.write(buffer, 0, n)
                    }
                    output.toByteArray()
                }
                remote = if (revision == "\"0\"" && bytes.isEmpty()) SyncState() else open(bytes)
            } finally { get.disconnect() }

            require(remote == remote.partition(extended))
            val next = local.merge(remote)
            if (next == remote) return next
            val body = seal(next)
            check(active())
            val put = connection(extended)
            try {
                put.requestMethod = "PUT"
                put.setRequestProperty("If-Match", revision)
                put.setRequestProperty("Content-Type", "application/octet-stream")
                put.doOutput = true
                put.setFixedLengthStreamingMode(body.size)
                put.outputStream.use { it.write(body) }
                when (put.responseCode) {
                    204 -> return next
                    412 -> Unit
                    else -> error("sync unavailable")
                }
            } finally { put.disconnect() }
        }
        error("Concurrent sync")
    }
}
