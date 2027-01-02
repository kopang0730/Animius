package com.lanlinju.animius.data.remote.parse

import android.net.Uri
import com.lanlinju.animius.sync.belongs
import com.lanlinju.animius.sync.canonical
import java.net.URI
import org.json.JSONObject
import com.lanlinju.animius.data.remote.dto.AnimeBean
import com.lanlinju.animius.data.remote.dto.AnimeDetailBean
import com.lanlinju.animius.data.remote.dto.EpisodeBean
import com.lanlinju.animius.data.remote.dto.HomeBean
import com.lanlinju.animius.data.remote.dto.VideoBean
import com.lanlinju.animius.data.remote.parse.util.CaptchaCookieManager
import com.lanlinju.animius.data.remote.parse.util.WebViewUtil
import com.lanlinju.animius.util.DownloadManager
import com.lanlinju.animius.util.getDefaultDomain
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.select.Elements
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi

object GirigiriSource : AnimeSource {

    private const val LOG_TAG = "GirigiriSource"

    override val DEFAULT_DOMAIN: String = "https://bg.girigirilove.com"
    override var baseUrl: String = getDefaultDomain()
    private val webViewUtil: WebViewUtil by lazy { WebViewUtil() }

    override fun onExit() {
        webViewUtil.clearWeb()
    }

    override suspend fun getSearchData(query: String, page: Int): List<AnimeBean> {
        val searchUrl = "${baseUrl}/search/${query}----------${page}---/"

        // 获取保存的 Cookie
        val cookies = CaptchaCookieManager.getCookies(CaptchaCookieManager.CUR_KEY_COOKIE)
        val headers = if (cookies.isNotEmpty()) {
            mapOf("Cookie" to cookies)
        } else {
            emptyMap()
        }

        val source = DownloadManager.getHtml(searchUrl, headers)
        val document = Jsoup.parse(source)

        // 检测验证码对话框: button.verify-submit + input[name=verify]
        val hasCaptcha = document.select("button.verify-submit").isNotEmpty() &&
                document.select("input[name=verify]").isNotEmpty()
        if (hasCaptcha) {
            // Cookie 已失效，清除对应 URL 的 Cookie
            CaptchaCookieManager.clearCookies(CaptchaCookieManager.CUR_KEY_COOKIE)
            // 记录需要验证码的 URL
            CaptchaCookieManager.captchaUrl = searchUrl
            return emptyList()
        }

        val animeList = mutableListOf<AnimeBean>()
        document.select("div.search-list").forEach { el ->
            val title = el.select("h3").text()
            val url = canonical(el.select("a").attr("href"), "Girigiri") ?: return@forEach
            val imgUrl = el.select("img").attr("data-src").padDomain()
            animeList.add(AnimeBean(title = title, img = imgUrl, url = url))
        }
        return animeList
    }

    override suspend fun getWeekData(): MutableMap<Int, List<AnimeBean>> {
        val source = DownloadManager.getHtml(baseUrl)
        val document = Jsoup.parse(source)
        val elements = document.select("div#week-module-box")
        val weekMap = mutableMapOf<Int, List<AnimeBean>>()
        elements.select("div.public-r").forEachIndexed { index, element ->
            val dayList = getAnimeList(element.select("div.public-list-box"))
            weekMap[index] = dayList
        }
        return weekMap
    }

    override suspend fun getHomeData(): List<HomeBean> {
        val source = DownloadManager.getHtml(baseUrl)
        val document = Jsoup.parse(source)
        val elements = document.select("div.wow").drop(1)
        val homeBeanList = mutableListOf<HomeBean>()
        for ((i, el) in elements.withIndex()) {
            if (i == 1 || i == elements.lastIndex) continue
            val title = el.select("div.title-left > h4").text()
            val moreUrl = el.select("div.title-right > a").attr("href")
            val homeItemBeanList = getAnimeList(el.select("div.public-list-box"))
            homeBeanList.add(HomeBean(title = title, moreUrl = moreUrl, animes = homeItemBeanList))
        }

        return homeBeanList
    }

    override suspend fun getAnimeDetail(detailUrl: String): AnimeDetailBean {
        val path = requireNotNull(canonical(detailUrl, "Girigiri"))
        val source = DownloadManager.getHtml(baseUrl.trimEnd('/') + path)
        val document = Jsoup.parse(source)
        val main = document.select("div.vod-detail")
        val title = main.select("h3").text()
        val desc = main.select("div#height_limit").text()
        val imgUrl = main.select("img").attr("data-src").padDomain()
        val tags = main.select(".slide-info a[href^=/show/]").map { it.text() }
        val channels = getAnimeEpisodes(path, document.select("div.anthology-list").select("ul"))
        val relatedAnimes =
            getAnimeList(document.select("div.public-pic-b"))
        return AnimeDetailBean(title, imgUrl, desc, tags, relatedAnimes, channels = channels)
    }

    private fun getAnimeList(elements: Elements): List<AnimeBean> {
        val animeList = mutableListOf<AnimeBean>()
        elements.forEach { el ->
            el.select("div.public-list-div > a").apply {
                val title = attr("title")
                val url = canonical(attr("href"), "Girigiri") ?: return@forEach
                val imgUrl = select("img").attr("data-src").padDomain()
                val episodeName = select("span.public-list-prb").text()
                animeList.add(
                    AnimeBean(
                        title = title,
                        img = imgUrl,
                        url = url,
                        episodeName = episodeName
                    )
                )
            }
        }
        return animeList
    }

    override suspend fun getVideoData(episodeUrl: String): VideoBean {
        val path = requireNotNull(canonical(episodeUrl, "Girigiri", true))
        val url = baseUrl.trimEnd('/') + path
        val source = DownloadManager.getHtml(url)
        val document = Jsoup.parse(source)
        val videoUrl = getVideoUrl(document, path)
        return VideoBean(videoUrl)
    }

    @OptIn(ExperimentalEncodingApi::class)
    private fun getVideoUrl(document: Document, path: String): String {
        for (script in document.select(".player-box .player-left script:not([src])")) {
            val text = script.data().trim()
            if (!text.startsWith("var player_")) continue
            val item = runCatching { JSONObject(text.substring(text.indexOf('{'), text.lastIndexOf('}') + 1)) }
                .getOrNull() ?: continue
            if (item.optString("flag") != "play" || item.optInt("points", -1) != 0 ||
                item.optInt("trysee", -1) != 0 || path != "/playGV${item.optString("id")}-${item.optInt("sid")}-${item.optInt("nid")}/") continue
            val raw = item.optString("url")
            if (raw.length >= 16384) continue
            val uri = runCatching { URI(Uri.decode(String(Base64.decode(raw), Charsets.UTF_8))) }.getOrNull() ?: continue
            if (uri.isOpaque || uri.scheme != "https" || uri.query != null || uri.fragment != null || ".." in uri.path.split('/')) continue
            if (uri.rawAuthority == "akua.girigirilove.com" && uri.path.endsWith(".m3u8") ||
                uri.rawAuthority in listOf("ana.girigirilove.com", "asuna.girigirilove.com") && uri.path.endsWith(".mp4")) {
                return uri.toString()
            }
        }
        error("当前线路没有可播放的公开视频")
    }

    private fun getAnimeEpisodes(path: String, elements: Elements): Map<Int, List<EpisodeBean>> {
        val channels = mutableMapOf<Int, List<EpisodeBean>>()
        elements.forEach { e ->
            val dramaElements = e.select("li").select("a")
            val episodes = mutableListOf<EpisodeBean>()
            dramaElements.forEach { el ->
                val name = el.text()
                val url = el.attr("href")
                if (belongs(path, url)) episodes.add(EpisodeBean(name, url))
            }
            if (episodes.isNotEmpty()) channels[channels.size] = episodes
        }

        return channels
    }

    private fun String.padDomain(): String {
        return runCatching { URI(baseUrl).resolve(this).takeIf { it.scheme == "https" }?.toString() }.getOrNull().orEmpty()
    }
}
