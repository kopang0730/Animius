package com.lanlinju.animius.presentation.screen.main

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lanlinju.animius.BuildConfig
import com.lanlinju.animius.presentation.screen.history.SyncButton
import com.lanlinju.animius.presentation.screen.week.Dialogs
import com.lanlinju.animius.presentation.screen.week.WeekViewModel
import com.lanlinju.animius.sync.LibrarySync
import com.lanlinju.animius.util.SourceHolder

@Composable
internal fun ProfileScreen(
    sync: LibrarySync,
    onHistory: () -> Unit,
    onDownloads: () -> Unit,
    onAppearance: () -> Unit,
    onDanmaku: () -> Unit
) {
    val context = LocalContext.current
    val week = hiltViewModel<WeekViewModel>()
    val status by sync.status.collectAsStateWithLifecycle()
    val enabled by sync.enabled.collectAsStateWithLifecycle()
    val updating by week.isUpdateCheckInProgress.collectAsStateWithLifecycle()
    val available by week.isUpdateAvailable.collectAsStateWithLifecycle()
    var sources by remember { mutableStateOf(false) }
    var domains by remember { mutableStateOf(false) }
    var settings by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().background(colors.background).statusBarsPadding()
        .verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("我的", Modifier.widthIn(max = 640.dp).fillMaxWidth(),
            style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
        SyncButton(sync) { open ->
            Row(Modifier.widthIn(max = 640.dp).fillMaxWidth().clip(RoundedCornerShape(24.dp))
                .background(colors.primaryContainer).clickable(onClick = open).padding(18.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Icon(Icons.Rounded.CloudSync, null,
                    Modifier.background(colors.primary, CircleShape).padding(12.dp).size(26.dp), tint = colors.onPrimary)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("跨端同步", fontWeight = FontWeight.Bold, color = colors.onPrimaryContainer,
                        style = MaterialTheme.typography.titleMedium)
                    Text(if (enabled) status else "连接 Mac 或 Windows，接着看",
                        style = MaterialTheme.typography.bodySmall, color = colors.onPrimaryContainer)
                }
                Icon(Icons.Rounded.ChevronRight, null, tint = colors.onPrimaryContainer)
            }
        }
        Section {
            Option(Icons.Rounded.History, "播放记录", onHistory)
            Option(Icons.Rounded.Download, "离线下载", onDownloads)
        }
        Section {
            Option(Icons.Rounded.Layers, "切换片源", { sources = true }, SourceHolder.currentSourceMode.name)
            Option(Icons.Rounded.Language, "片源域名", { domains = true })
            Option(Icons.Rounded.Palette, "外观与主题", onAppearance)
            Option(Icons.Rounded.ChatBubbleOutline, "弹幕设置", onDanmaku)
            Option(Icons.Rounded.Tune, "偏好设置", { settings = true })
        }
        Section {
            Option(Icons.Rounded.SystemUpdate, "检查更新", { week.checkVersionUpdate(context) }, "v${BuildConfig.VERSION_NAME}")
        }
    }
    Dialogs(
        updateVersionName = { week.updateVersionName }, updateDescription = { week.updateDescription },
        showSourceSwitchDialog = sources, showSettingsDialog = settings, showDomainChangeDialog = domains,
        showVersionUpdateDialog = available, showLoadingIndicationDialog = updating,
        onDismissSourceSwitchDialog = { sources = false }, onDismissSettingsDialog = { settings = false },
        onDismissDomainChangeDialog = { domains = false }, onDismissUpdateDialog = week::dismissVersionUpdateDialog,
        onDismissLoadingIndicationDialog = week::dismissLoadingIndicationDialog,
        onDownloadUpdate = { week.downloadVersionUpdate(context, it) }, onRefresh = week::refresh
    )
}

@Composable
private fun Section(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.widthIn(max = 640.dp).fillMaxWidth().clip(RoundedCornerShape(20.dp))
        .background(MaterialTheme.colorScheme.surfaceContainerLowest), content = content)
}

@Composable
private fun Option(icon: ImageVector, title: String, action: () -> Unit, note: String = "") {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = action).padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.primary)
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        if (note.isNotEmpty()) Text(note, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Icon(Icons.Rounded.ChevronRight, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.outline)
    }
}
