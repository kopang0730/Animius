package com.lanlinju.animius.presentation.screen.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.lanlinju.animius.data.remote.parse.CatalogFilter

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CatalogFilters(filter: CatalogFilter, change: (CatalogFilter) -> Unit) {
    val names = listOf("地区", "年份", "季度", "题材")
    val values = listOf(filter.area, filter.year, filter.quarter, filter.genre)
    val choices = listOf(CatalogFilter.regions, CatalogFilter.years, CatalogFilter.seasons, CatalogFilter.genres)
    var open by remember { mutableIntStateOf(-1) }
    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(names.size) { i ->
            Pill(values[i].ifBlank { names[i] }, values[i].isNotBlank(), arrow = true) { open = i }
        }
    }
    if (open < 0) return
    val index = open
    ModalBottomSheet(onDismissRequest = { open = -1 }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(names[index], Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            TextButton(onClick = { change(CatalogFilter()); open = -1 }) { Text("重置筛选") }
        }
        LazyVerticalGrid(columns = GridCells.Adaptive(78.dp), modifier = Modifier.heightIn(max = 380.dp),
            contentPadding = PaddingValues(18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            items(listOf("") + choices[index]) { option ->
                Pill(option.ifBlank { "全部" }, option == values[index]) {
                    change(when (index) {
                        0 -> filter.copy(area = option)
                        1 -> filter.copy(year = option)
                        2 -> filter.copy(quarter = option)
                        else -> filter.copy(genre = option)
                    })
                    open = -1
                }
            }
        }
    }
}

@Composable
internal fun Pill(text: String, active: Boolean, arrow: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val color = if (active) colors.onPrimaryContainer else colors.onSurfaceVariant
    Row(Modifier.clip(CircleShape).background(if (active) colors.primaryContainer else colors.surfaceContainer)
        .clickable(onClick = onClick).heightIn(min = 38.dp).padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Text(text, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Medium, color = color)
        if (arrow) Icon(Icons.Rounded.ExpandMore, null, Modifier.size(16.dp), tint = color)
    }
}
