package com.lanlinju.animius.data.remote.parse

import com.lanlinju.animius.data.remote.dto.AnimeBean
import com.lanlinju.animius.data.remote.dto.AnimeDetailBean
import com.lanlinju.animius.data.remote.dto.EpisodeBean
import com.lanlinju.animius.data.remote.dto.HomeBean
import com.lanlinju.animius.data.remote.dto.VideoBean
import com.lanlinju.animius.sync.belongs
import com.lanlinju.animius.sync.canonical
import com.lanlinju.animius.sync.sourceFor
import com.lanlinju.animius.sync.soraniLabel
import com.lanlinju.animius.util.SourceMode
import java.net.URI
import java.net.URLEncoder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonPrimitive
import org.jsoup.Jsoup
import org.jsoup.nodes.Element

/** Public listings only. The web player itself handles any account or access requirements. */
class SiteSource(private val mode: SourceMode) : AnimeSource {
    private val animeX = mode == SourceMode.AnimeX
    override val DEFAULT_DOMAIN = requireNotNull(mode.siteOrigin)
    override var baseUrl = DEFAULT_DOMAIN

    private suspend fun load(path: String) = withContext(Dispatchers.IO) {
        Jsoup.connect(DEFAULT_DOMAIN + path).followRedirects(false).timeout(15000)
            .maxBodySize(8_000_000).execute().also { check(it.statusCode() == 200) }.body()
    }

    private fun poster(raw: String): String {
        if (raw.isBlank()) return ""
        val uri = runCatching { URI(DEFAULT_DOMAIN).resolve(raw) }.getOrNull() ?: return ""
        return if (uri.scheme == "https" && uri.rawAuthority in
            listOf(URI(DEFAULT_DOMAIN).host, "img.sorani.net", "bgmimg.anibt.net")) uri.toString() else ""
    }

    override suspend fun getAnimeDetail(detailUrl: String): AnimeDetailBean {
        require(sourceFor(detailUrl) == mode.name)
        return parseDetail(detailUrl, load(detailUrl))
    }

    internal fun parseDetail(path: String, html: String): AnimeDetailBean {
        val doc = Jsoup.parse(html)
        val title = doc.selectFirst("h1")?.text().orEmpty()
        require(title.isNotBlank())
        val image = if (animeX) doc.select("img.detail-poster").attr("src")
            else doc.select("meta[property=og:image]").attr("content")
        val desc = if (animeX) doc.select(".detail-synopsis").text()
            else doc.select("meta[name=description]").attr("content")
        val selector = if (animeX) "a.ep-btn[href]" else "a[href*=/episode/]"
        val episodes = doc.select(selector).mapNotNull { el ->
            val id = el.attr("href")
            if (!belongs(path, id) || id.length >= 256) return@mapNotNull null
            val name = if (animeX) el.text().ifBlank { el.attr("title") } else soraniLabel(id).orEmpty()
            EpisodeBean(name.take(512), id)
        }.distinctBy { it.url }
        return AnimeDetailBean(title.take(1000), poster(image), desc, relatedAnimes = emptyList(), episodes = episodes)
    }

    override suspend fun getVideoData(episodeUrl: String): VideoBean {
        require(canonical(episodeUrl, mode.name, true) == episodeUrl)
        return VideoBean(DEFAULT_DOMAIN + episodeUrl)
    }

    private fun cards(root: Element, selector: String) = root.select(selector).mapNotNull { a ->
        val path = a.attr("href")
        val name = a.attr("title")
        if (sourceFor(path) != mode.name || name.isBlank()) return@mapNotNull null
        AnimeBean(name, poster(a.select("img").attr("src")), path, a.select(".badge-ep").text())
    }.distinctBy { it.url }

    // Read named metadata fields in the public HTML without evaluating page scripts.
    private fun sorani(html: String): List<Pair<Int?, AnimeBean>> {
        val fields = Regex(""",(title|cover|updateWeekday):("(?:[^"\\]|\\.)*"|[0-9]+|null)""")
        return html.splitToSequence("{id:").drop(1).mapNotNull { part ->
            val id = part.substringBefore(",title:")
            if (id.length !in 1..18 || id.any { it !in '0'..'9' }) return@mapNotNull null
            val values = fields.findAll(part.take(8000)).associate { m ->
                m.groupValues[1] to runCatching { Json.parseToJsonElement(m.groupValues[2]).jsonPrimitive.content }.getOrNull()
            }
            val title = values["title"] ?: return@mapNotNull null
            val day = values["updateWeekday"]?.toIntOrNull()?.minus(1)
            day to AnimeBean(title, poster(values["cover"].orEmpty()), "/anime/mal/$id")
        }.distinctBy { it.second.url }.toList()
    }

    override suspend fun getHomeData() = listOf(HomeBean(if (animeX) "AnimeX" else "青空次元",
        animes = getSearchData("", 1)))

    override suspend fun getSearchData(query: String, page: Int): List<AnimeBean> {
        if (!animeX) return if (page != 1) emptyList() else sorani(load("/")).map { it.second }
            .filter { it.title.contains(query, ignoreCase = true) }
        val path = if (query.isBlank()) "/anime/jp?page=$page"
            else "/search?q=${URLEncoder.encode(query, "UTF-8")}&page=$page"
        return cards(Jsoup.parse(load(path)), "article.anime-card a")
    }

    override suspend fun getWeekData(): Map<Int, List<AnimeBean>> {
        if (!animeX) {
            val shows = sorani(load("/anime/schedule"))
            return (0..6).associateWith { day -> shows.filter { it.first == day }.map { it.second } }
        }
        val rows = Jsoup.parse(load("/schedule")).select(".sched-day-card")
        return (0..6).associateWith { day ->
            val row = rows.firstOrNull { it.select(".sched-day-title").text().startsWith("周" + "一二三四五六日"[day]) }
            if (row == null) emptyList() else cards(row, "a.sched-item-thumb")
        }
    }
}
