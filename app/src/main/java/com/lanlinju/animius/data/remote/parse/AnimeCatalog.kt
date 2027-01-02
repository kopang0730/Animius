package com.lanlinju.animius.data.remote.parse

import com.lanlinju.animius.domain.model.Anime
import com.lanlinju.animius.sync.canonical
import com.lanlinju.animius.util.DownloadManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import org.jsoup.Jsoup
import java.time.Year

@Serializable
data class CatalogFilter(
    val area: String = "日本",
    val year: String = "",
    val quarter: String = "",
    val genre: String = "",
    val popular: Boolean = false
) {
    companion object {
        val regions = listOf("日本", "中国", "欧美")
        val years = (Year.now().value downTo 2001).map(Int::toString) + "2000以前"
        val seasons = listOf("1月", "4月", "7月", "10月")
        val genres = listOf("奇幻", "冒险", "战斗", "治愈", "校园", "搞笑", "热血", "科幻", "青春", "爱情",
            "恋爱", "悬疑", "推理", "运动", "励志", "魔法", "竞技", "机战", "历史", "游戏", "职场", "剧情", "剧场版", "TV", "OVA")
    }

    fun path(page: Int): String {
        require(page > 0)
        val type = genre.takeIf { it in listOf("TV", "剧场版", "OVA") } ?: "all"
        val tag = genre.takeIf { type == "all" && it in genres } ?: "all"
        val season = quarter.takeIf { it in seasons }?.removeSuffix("月") ?: "all"
        val date = year.takeIf { it in years } ?: "all"
        val region = area.takeIf { it in regions } ?: "all"
        val order = if (popular) "点击量" else "time"
        return "/catalog/$type-$date-all-$tag-all-$order-$page-$region-$season-all"
    }
}

data class CatalogPage(val shows: List<Anime>, val hasNext: Boolean)

// AGE exposes all four filters on one paginated directory. Keep the same detail IDs
// as search and LibrarySync even when the site serves relative or http links.
internal object AnimeCatalog {
    suspend fun load(filter: CatalogFilter, page: Int) = withContext(Dispatchers.IO) {
        parse(DownloadManager.getHtml(AgedmSource.baseUrl.trimEnd('/') + filter.path(page)))
    }

    fun parse(html: String): CatalogPage {
        val doc = Jsoup.parse(html, "https://www.agedm.io/")
        require(doc.title().contains("AGE动漫") && !doc.title().contains("丢失")) { "目录暂不可用" }
        val shows = doc.select(".cata_video_item").mapNotNull { item ->
            val link = item.selectFirst("h5 a[href]") ?: return@mapNotNull null
            val path = canonical(link.attr("href"), "Agedm") ?: return@mapNotNull null
            val title = link.text().trim().ifEmpty { return@mapNotNull null }
            val img = item.selectFirst("img")
            val poster = img?.absUrl("data-original").orEmpty().ifEmpty { img?.absUrl("src").orEmpty() }
            Anime(title, poster.replaceFirst(Regex("^http:"), "https:"), "https://www.agedm.io$path",
                item.select(".video_play_status").text().replace("(完结)", " 完"))
        }.distinctBy { it.detailUrl }
        return CatalogPage(shows, shows.isNotEmpty() && doc.select("a.page-link[href]").any { it.text() == "下一页" })
    }
}
