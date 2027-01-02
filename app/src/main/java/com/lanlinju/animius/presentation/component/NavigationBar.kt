package com.lanlinju.animius.presentation.component

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback

enum class NavigationBarPath(val label: String, val icon: ImageVector) {
    Home("推荐", Icons.Rounded.Explore),
    Week("时间表", Icons.Rounded.CalendarMonth),
    Favourite("追番", Icons.Rounded.Favorite),
    Profile("我的", Icons.Rounded.Person)
}

@Composable
fun AdaptiveNavigationBar(
    current: Int,
    onSelect: (Int) -> Unit,
    isWideScreen: Boolean,
    modifier: Modifier = Modifier
) {
    val feedback = LocalHapticFeedback.current
    val select: (Int) -> Unit = { index ->
        if (current != index) {
            feedback.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            onSelect(index)
        }
    }
    val surface = MaterialTheme.colorScheme.surfaceContainerLowest
    if (isWideScreen) {
        NavigationRail(modifier, containerColor = surface) {
            NavigationBarPath.entries.forEachIndexed { i, item ->
                NavigationRailItem(selected = i == current, onClick = { select(i) },
                    icon = { TabIcon(item, i == current) }, label = { Text(item.label) })
            }
        }
    } else {
        NavigationBar(modifier, containerColor = surface) {
            NavigationBarPath.entries.forEachIndexed { i, item ->
                NavigationBarItem(selected = i == current, onClick = { select(i) },
                    icon = { TabIcon(item, i == current) }, label = { Text(item.label) },
                    colors = NavigationBarItemDefaults.colors(
                        selectedIconColor = MaterialTheme.colorScheme.onPrimaryContainer,
                        selectedTextColor = MaterialTheme.colorScheme.primary,
                        indicatorColor = MaterialTheme.colorScheme.primaryContainer
                    ))
            }
        }
    }
}

@Composable
private fun TabIcon(item: NavigationBarPath, selected: Boolean) {
    val scale by animateFloatAsState(if (selected) 1.08f else .94f, spring(.55f), label = "tab")
    Icon(item.icon, null, Modifier.scale(scale))
}
