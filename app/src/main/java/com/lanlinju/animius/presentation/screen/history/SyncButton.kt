package com.lanlinju.animius.presentation.screen.history

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CloudSync
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.lanlinju.animius.sync.LibrarySync
import com.lanlinju.animius.sync.SyncAccount

@Composable
fun SyncButton(
    sync: LibrarySync,
    trigger: @Composable (() -> Unit) -> Unit = { open ->
        IconButton(onClick = open) { Icon(Icons.Outlined.CloudSync, contentDescription = "跨端同步") }
    }
) {
    var visible by remember { mutableStateOf(false) }
    var code by remember { mutableStateOf("") }
    val status by sync.status.collectAsState()
    val enabled by sync.enabled.collectAsState()
    val busy by sync.busy.collectAsState()
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        result.contents?.let { code = it.take(400); visible = true }
    }
    trigger { visible = true }
    if (!visible) return
    val host = remember(code) { runCatching { SyncAccount(code).host }.getOrNull() }
    val dismiss = { visible = false; code = "" }
    LaunchedEffect(enabled) { if (enabled) code = "" }
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text("跨端同步") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(status, color = MaterialTheme.colorScheme.primary)
                Text("在 Mac、Windows 和 Android 间同步 Silisili、AGE、GiriGiri、AnimeX 和青空次元（Sorani）的收藏、集数和观看进度。取消收藏、删除历史也会同步。")
                if (enabled) {
                    TextButton(onClick = { sync.disconnect() }, enabled = !busy) { Text("断开同步，保留本地记录") }
                } else {
                    Text("在 Mac 的「跨端同步」中显示配对码。请仅扫描自己的二维码。")
                    OutlinedButton(onClick = {
                        scanner.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                            .setPrompt("扫描 Mac 上的配对码").setBeepEnabled(false).setBarcodeImageEnabled(false))
                    }) { Text("扫描 Mac 配对码") }
                    OutlinedTextField(value = code, onValueChange = { code = it.take(400) }, singleLine = true,
                        label = { Text("或粘贴配对码") }, visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth())
                    if (code.isNotEmpty()) Text(host?.let { "将连接 $it" } ?: "配对码无效")
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { sync.sync(if (enabled) null else code) },
                enabled = !busy && (enabled || host != null)) { Text(if (enabled) "立即同步" else "配对并合并") }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text("关闭") } }
    )
}
