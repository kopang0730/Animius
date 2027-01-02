package com.lanlinju.animius.presentation.screen.home

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil.compose.AsyncImage
import com.lanlinju.animius.data.remote.parse.CatalogFilter
import com.lanlinju.animius.domain.model.Anime
import com.lanlinju.animius.domain.model.History
import com.lanlinju.animius.presentation.screen.week.SourceSwitchDialog
import com.lanlinju.animius.presentation.screen.week.WeekViewModel
import com.lanlinju.animius.sync.playTime
import com.lanlinju.animius.util.*
import kotlinx.coroutines.launch

@Composable
fun HomeScreen(
    model: HomeViewModel,
    onDetail: (String, SourceMode) -> Unit,
    onPlay: (String) -> Unit,
    onSearch: () -> Unit,
    onHistory: () -> Unit
) {
    val context = LocalContext.current
    val recent by model.recent.collectAsStateWithLifecycle()
    val week = hiltViewModel<WeekViewModel>()
    var filter by rememberPreference("catalog.v2", CatalogFilter(), CatalogFilter.serializer())
    var directory by rememberPreference("catalog.selected", true)
    var grid by rememberPreference(KEY_USE_GRID_LAYOUT, true)
    var background by rememberPreference(KEY_HOME_BACKGROUND_URI, "")
    var group by rememberSaveable { mutableIntStateOf(0) }
    var sources by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var resuming by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    val state = rememberLazyGridState()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            background = uri.toString()
        }
    }
    LaunchedEffect(directory, filter) {
        if (directory) model.browse(filter) else model.loadFeed()
    }
    val sections = model.feed.data.orEmpty()
    val mode = if (directory) SourceMode.Agedm else SourceHolder.currentSourceMode
    val open: (Anime) -> Unit = { onDetail(it.detailUrl, mode) }
    val refresh = { if (directory) model.browse(filter, reset = true) else model.loadFeed(reload = true) }

    LazyVerticalGrid(
        columns = if (isWideScreen(context)) GridCells.Adaptive(140.dp) else GridCells.Fixed(3),
        state = state,
        modifier = Modifier.fillMaxSize().background(colors.background).statusBarsPadding(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 24.dp),
        horizontalArrangement = Arrangement.spacedBy(11.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("Animius", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.ExtraBold,
                    color = colors.primary, letterSpacing = (-.8).sp)
                Spacer(Modifier.width(16.dp))
                Row(Modifier.weight(1f).clip(CircleShape).background(colors.surfaceContainer)
                    .clickable(onClick = onSearch).heightIn(min = 44.dp).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
                    Text("搜索番剧", color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, maxLines = 1)
                }
                IconButton(onClick = onHistory) { Icon(Icons.Rounded.History, "播放记录", tint = colors.onSurfaceVariant) }
            }
        }
        if (background.isNotBlank()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                AsyncImage(Uri.parse(background), "更换首页背景", Modifier.fillMaxWidth().height(144.dp)
                    .clip(RoundedCornerShape(22.dp)).clickable { picker.launch(arrayOf("image/*")) },
                    contentScale = ContentScale.Crop)
            }
        }
        recent?.let { record ->
            item(span = { GridItemSpan(maxLineSpan) }) {
                ContinueCard(record, resuming, onDetail = { onDetail(record.detailUrl, record.sourceMode) }) {
                    if (!resuming) scope.launch {
                        resuming = true
                        try {
                            onPlay(model.resume(record))
                        } finally {
                            resuming = false
                        }
                    }
                }
            }
        }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Heading("发现", directory) { directory = true }
                    Spacer(Modifier.width(18.dp))
                    Heading("片源推荐", !directory) { directory = false }
                    Spacer(Modifier.weight(1f))
                    if (directory) {
                        TextButton(onClick = { filter = filter.copy(popular = !filter.popular) },
                            contentPadding = PaddingValues(horizontal = 6.dp)) {
                            Icon(Icons.Rounded.SwapVert, null, Modifier.size(18.dp))
                            Text(if (filter.popular) "最热" else "最新")
                        }
                    } else {
                        TextButton(onClick = { sources = true }) {
                            Text(mode.name, maxLines = 1)
                            Icon(Icons.Rounded.ExpandMore, null, Modifier.size(18.dp))
                        }
                    }
                    Box {
                        IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreHoriz, "首页设置") }
                        DropdownMenu(menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem({ Text("刷新") }, onClick = { menu = false; refresh() })
                            DropdownMenuItem({ Text("切换片源") }, onClick = { menu = false; sources = true })
                            DropdownMenuItem({ Text(if (grid) "横排浏览" else "海报网格") },
                                onClick = { menu = false; directory = false; grid = !grid })
                            DropdownMenuItem({ Text("首页背景") }, onClick = { menu = false; picker.launch(arrayOf("image/*")) })
                            if (background.isNotBlank()) DropdownMenuItem({ Text("移除背景") },
                                onClick = { menu = false; background = "" })
                        }
                    }
                }
                if (directory) {
                    CatalogFilters(filter) { filter = it }
                } else if (grid && sections.isNotEmpty()) {
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(sections.size) { index ->
                            Pill(sections[index].title, index == group) { group = index }
                        }
                    }
                }
            }
        }
        if (directory) {
            items(model.shows, key = { it.detailUrl }) { Poster(it, onClick = open) }
        } else if (grid) {
            val section = sections.getOrNull(group) ?: sections.firstOrNull()
            items(section?.animeList.orEmpty()) { Poster(it, onClick = open) }
        } else {
            items(sections.size, span = { GridItemSpan(maxLineSpan) }) { index ->
                val section = sections[index]
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(section.title, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(section.animeList) { Poster(it, Modifier.width(124.dp), open) }
                    }
                }
            }
        }
        val busy = if (directory) model.loading else model.feed is Resource.Loading
        if (busy && (!directory || model.shows.isEmpty())) {
            items(6) {
                Box(Modifier.fillMaxWidth().aspectRatio(.70f).clip(RoundedCornerShape(16.dp)).background(colors.surfaceContainer))
            }
        }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                when {
                    busy -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    if (directory) model.failed else model.feed is Resource.Error -> {
                        Text("暂时无法连接 ${mode.name}", color = colors.onSurfaceVariant)
                        Row {
                            TextButton(onClick = { if (directory) model.more() else refresh() }) { Text("重试") }
                            TextButton(onClick = { sources = true }) { Text("切换片源") }
                        }
                    }
                    directory && model.hasNext -> TextButton(onClick = model::more) { Text("加载更多") }
                    directory && model.shows.isEmpty() -> {
                        Text("没有符合条件的番剧", color = colors.onSurfaceVariant)
                        TextButton(onClick = { filter = CatalogFilter() }) { Text("重置筛选") }
                    }
                    !directory && sections.isEmpty() -> TextButton(onClick = { sources = true }) { Text("暂无推荐，切换片源") }
                }
            }
        }
    }
    if (sources) SourceSwitchDialog(onDismissRequest = { sources = false }) {
        group = 0
        directory = false
        model.loadFeed(reload = true)
        week.refresh()
    }
}

@Composable
private fun Heading(text: String, selected: Boolean, click: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Text(text, Modifier.clickable(onClick = click).padding(vertical = 8.dp),
        fontSize = if (selected) 22.sp else 17.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
        color = if (selected) colors.onSurface else colors.onSurfaceVariant)
}

@Composable
internal fun Poster(anime: Anime, modifier: Modifier = Modifier, onClick: (Anime) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.clip(RoundedCornerShape(14.dp)).clickable { onClick(anime) }) {
        Box(Modifier.fillMaxWidth().aspectRatio(.70f).clip(RoundedCornerShape(15.dp)).background(colors.surfaceContainer)) {
            Icon(Icons.Rounded.Movie, null, Modifier.align(Alignment.Center), tint = colors.outlineVariant)
            AsyncImage(anime.img, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            if (anime.episodeName.isNotBlank()) {
                Box(Modifier.fillMaxWidth().align(Alignment.BottomStart)
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(.78f))))
                    .padding(start = 9.dp, end = 6.dp, top = 22.dp, bottom = 7.dp)) {
                    Text(anime.episodeName, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.labelSmall)
                }
            }
        }
        Text(anime.title, Modifier.padding(top = 7.dp, start = 2.dp, end = 2.dp), maxLines = 2,
            overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.SemiBold, lineHeight = 19.sp, color = colors.onSurface)
    }
}

@Composable
internal fun ContinueCard(record: History, busy: Boolean, onDetail: () -> Unit, onPlay: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(colors.primaryContainer)
        .clickable(enabled = !busy, onClick = onPlay)) {
        AsyncImage(record.imgUrl, null, Modifier.matchParentSize(), contentScale = ContentScale.Crop, alpha = .28f)
        Row(Modifier.fillMaxWidth()
            .background(Brush.horizontalGradient(listOf(colors.primaryContainer, colors.primaryContainer.copy(.95f),
                colors.primaryContainer.copy(.28f))))
            .padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(13.dp)) {
            AsyncImage(record.imgUrl, "查看番剧详情", Modifier.size(68.dp, 94.dp).clip(RoundedCornerShape(13.dp))
                .background(colors.surfaceVariant).clickable(onClick = onDetail), contentScale = ContentScale.Crop)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Text("继续观看", style = MaterialTheme.typography.labelMedium,
                    color = colors.primary, fontWeight = FontWeight.Bold)
                Text(record.title, color = colors.onPrimaryContainer, fontWeight = FontWeight.Bold,
                    style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text("${record.lastEpisodeName}  ·  ${playTime(record.lastPositionMs)}",
                    color = colors.onPrimaryContainer, style = MaterialTheme.typography.bodyMedium,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            Box(Modifier.size(46.dp).background(colors.primary, CircleShape), contentAlignment = Alignment.Center) {
                if (busy) CircularProgressIndicator(Modifier.size(22.dp), color = colors.onPrimary, strokeWidth = 2.dp)
                else Icon(Icons.Rounded.PlayArrow, "接着播放", Modifier.size(30.dp), tint = colors.onPrimary)
            }
        }
    }
}
