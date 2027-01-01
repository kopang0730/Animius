package com.lanlinju.animius.util

const val CROSSFADE_DURATION = 500
const val VIDEO_ASPECT_RATIO = 1.778f

const val LOW_CONTENT_ALPHA = 0.35f

val TABS = listOf("一", "二", "三", "四", "五", "六", "日")

const val CRASH_LOG_FILE = "anime_crash_logs.txt"

const val GITHUB_ADDRESS = "https://github.com/lanlinju/Animius"
val companionBuild = com.lanlinju.animius.BuildConfig.APPLICATION_ID == "com.kopang0730.animius"
private val updateOwner = if (companionBuild) "kopang0730" else "lanlinju"
val CHECK_UPDATE_ADDRESS = "https://api.github.com/repos/$updateOwner/Animius/releases/latest"
val GITHUB_RELEASE_ADDRESS = "https://github.com/$updateOwner/Animius/releases/latest"

fun androidUpdate(tag: String, urls: List<String>): String? {
    if (!companionBuild) return urls.firstOrNull { it.endsWith(".apk") } ?: urls.firstOrNull()
    val number = tag.removePrefix("macos-v")
    if (!tag.startsWith("macos-v") || !number.matches(Regex("""[0-9]{1,2}\.[0-9]{1,2}\.[0-9]{1,2}"""))) return null
    fun code(version: String) = version.split(".").fold(0) { n, part -> n * 100 + part.toInt() }
    if (code(number) <= com.lanlinju.animius.BuildConfig.VERSION_CODE) return null
    return urls.firstOrNull { it == "https://github.com/kopang0730/Animius/releases/download/$tag/Animius-$number-android.apk" }
}

const val ANIME_DATABASE = "anime_database.db"
const val FAVOURITE_TABLE = "favourite_table"
const val HISTORY_TABLE = "history_table"
const val EPISODE_TABLE = "episode_table"
const val DOWNLOAD_TABLE = "download_table"
const val DOWNLOAD_DETAIL_TABLE = "download_detail_table"

const val SEARCH_PAGE_SIZE = 10

const val KEY_DOWNLOAD_UPDATE_URL = "downloadUpdateUrl"

const val DefaultUserAgent =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/58.0.3029.110 Safari/537.3"
