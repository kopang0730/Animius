package com.lanlinju.animius.util

import com.lanlinju.animius.BuildConfig
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class ReleaseEntry(
    @SerialName("tag_name") val tag: String,
    val body: String? = null,
    val draft: Boolean = false,
    val prerelease: Boolean = false,
    val assets: List<Asset> = emptyList()
) {
    @Serializable
    data class Asset(@SerialName("browser_download_url") val url: String)
}

internal data class AndroidUpdate(val version: String, val description: String, val url: String, val code: Int)

internal object AndroidReleases {
    private val json = Json { ignoreUnknownKeys = true }
    private val tagPattern = Regex("""(?:android|macos)-v((?:0|[1-9]\d?)\.(?:0|[1-9]\d?)\.(?:0|[1-9]\d?))""")

    // Older combined releases and Android-only releases can coexist with unrelated desktop builds.
    fun select(feed: String, installed: Int): AndroidUpdate? =
        json.decodeFromString<List<ReleaseEntry>>(feed).mapNotNull { entry ->
            if (entry.draft || entry.prerelease) return@mapNotNull null
            val version = tagPattern.matchEntire(entry.tag)?.groupValues?.get(1) ?: return@mapNotNull null
            val code = version.split('.').fold(0) { n, part -> n * 100 + part.toInt() }
            val url = "https://github.com/kopang0730/Animius/releases/download/${entry.tag}/Animius-$version-android.apk"
            if (code <= installed || entry.assets.none { it.url == url }) return@mapNotNull null
            AndroidUpdate("v$version", entry.body.orEmpty(), url, code)
        }.maxByOrNull { it.code }

    suspend fun check(): AndroidUpdate? {
        if (companionBuild) {
            val feed = DownloadManager.getHtml("https://api.github.com/repos/kopang0730/Animius/releases?per_page=50")
            return select(feed, BuildConfig.VERSION_CODE)
        }
        val release = json.decodeFromString<ReleaseEntry>(
            DownloadManager.getHtml("https://api.github.com/repos/lanlinju/Animius/releases/latest")
        )
        if (release.tag == "v${BuildConfig.VERSION_NAME}") return null
        val url = release.assets.firstOrNull { it.url.endsWith(".apk") }?.url ?: return null
        return AndroidUpdate(release.tag, release.body.orEmpty(), url, 0)
    }
}
