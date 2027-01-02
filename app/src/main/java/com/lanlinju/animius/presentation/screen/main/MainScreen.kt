package com.lanlinju.animius.presentation.screen.main

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.hilt.navigation.compose.hiltViewModel
import com.lanlinju.animius.presentation.component.AdaptiveNavigationBar
import com.lanlinju.animius.presentation.component.NavigationBarPath
import com.lanlinju.animius.presentation.screen.favourite.FavouriteScreen
import com.lanlinju.animius.presentation.screen.home.HomeScreen
import com.lanlinju.animius.presentation.screen.home.HomeViewModel
import com.lanlinju.animius.presentation.screen.week.VersionUpdateDialog
import com.lanlinju.animius.presentation.screen.week.WeekScreen
import com.lanlinju.animius.util.SourceMode
import com.lanlinju.animius.util.isWideScreen
import kotlinx.coroutines.launch

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MainScreen(
    onNavigateToAnimeDetail: (detailUrl: String, mode: SourceMode) -> Unit,
    onNavigateToVideoPlay: (String) -> Unit,
    onNavigateToHistory: () -> Unit,
    onNavigateToDownload: () -> Unit,
    onNavigateToSearch: () -> Unit,
    onNavigateToAppearance: () -> Unit,
    onNavigateToDanmakuSettings: () -> Unit,
) {
    val viewModel = hiltViewModel<MainViewModel>()
    val showVersionUpdateDialog by viewModel.showVersionUpdateDialog.collectAsState()
    val home = hiltViewModel<HomeViewModel>()
    val pagerState = rememberPagerState() { NavigationBarPath.entries.size }
    val scope = rememberCoroutineScope()

    val configuration = LocalConfiguration.current // 屏幕方向改变会触发 recompose
    val context = LocalContext.current

    // 在屏幕方向变化时更新 isWideScreen
    val isWideScreen = remember(configuration.orientation) { isWideScreen(context) }

    val navigationBar: @Composable () -> Unit = {
        AdaptiveNavigationBar(
            current = pagerState.targetPage,
            onSelect = { index -> scope.launch { pagerState.scrollToPage(index) } },
            isWideScreen = isWideScreen,
        )
    }

    val pagerContent: @Composable (Modifier) -> Unit = { modifier ->
        HorizontalPager(
            state = pagerState,
            userScrollEnabled = false,
            modifier = modifier
        ) { page ->
            when (NavigationBarPath.entries[page]) {
                NavigationBarPath.Home -> HomeScreen(home, onNavigateToAnimeDetail, onNavigateToVideoPlay,
                    onNavigateToSearch, onNavigateToHistory)
                NavigationBarPath.Week -> WeekScreen(
                    onNavigateToAnimeDetail = onNavigateToAnimeDetail,
                    onNavigateToSearch = onNavigateToSearch,
                    onNavigateToHistory = onNavigateToHistory,
                    onNavigateToDownload = onNavigateToDownload,
                    onNavigateToAppearance = onNavigateToAppearance,
                    onNavigateToDanmakuSettings = onNavigateToDanmakuSettings
                )

                NavigationBarPath.Favourite -> FavouriteScreen(onNavigateToAnimeDetail)
                NavigationBarPath.Profile -> ProfileScreen(home.sync, onNavigateToHistory, onNavigateToDownload,
                    onNavigateToAppearance, onNavigateToDanmakuSettings)
            }
        }
    }

    if (isWideScreen) {
        Row(
            modifier = Modifier
                .fillMaxSize()
                .displayCutoutPadding()
        ) {
            navigationBar()
            pagerContent(
                Modifier
                    .fillMaxHeight()
                    .weight(1f)
            )
        }
    } else {
        Column(modifier = Modifier.fillMaxSize()) {
            pagerContent(
                Modifier
                    .fillMaxWidth()
                    .weight(1f)
            )
            navigationBar()
        }
    }

    if (showVersionUpdateDialog) {
        VersionUpdateDialog(
            updateVersionName = viewModel.updateVersionName,
            updateDescription = viewModel.updateDescription,
            onDismissUpdateDialog = viewModel::dismissUpdateDialog,
            onDownloadUpdate = {
                viewModel.dismissUpdateDialog()
                viewModel.downloadUpdate(context)
            }
        )
    }
}
