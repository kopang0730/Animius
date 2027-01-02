package com.lanlinju.animius.presentation.screen.videoplayer

import android.annotation.SuppressLint
import android.content.Intent
import android.net.Uri
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.lanlinju.animius.domain.model.Video
import com.lanlinju.animius.sync.playTime
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun SitePlayer(video: Video, origin: String, save: (Long) -> Unit, back: () -> Unit) {
    val context = LocalContext.current
    val url = video.url
    require(url == origin + video.episodeUrl && video.episodeUrl.startsWith("/"))
    val script = remember(url) {
        val code = context.assets.open("animius-progress.js").bufferedReader().use { it.readText() }
        "$code(${JSONObject.quote(url)}, ${video.lastPlayPosition})"
    }
    var fullscreen by remember { mutableStateOf<View?>(null) }
    var callback by remember { mutableStateOf<WebChromeClient.CustomViewCallback?>(null) }
    var position by remember(url) { mutableLongStateOf(video.lastPlayPosition) }
    var edit by remember { mutableStateOf(false) }
    var active by remember(url) { mutableStateOf(true) }
    var input by remember { mutableStateOf("") }
    val web = remember(url) {
        WebView(context).apply {
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val target = request.url
                    return target.scheme != "https" || (request.isForMainFrame && target.encodedAuthority != Uri.parse(origin).host)
                }
            }
            webChromeClient = object : WebChromeClient() {
                override fun onShowCustomView(view: View, cb: CustomViewCallback) {
                    if (fullscreen != null) { cb.onCustomViewHidden(); return }
                    callback = cb
                    fullscreen = view
                }
                override fun onHideCustomView() {
                    fullscreen = null
                    callback?.onCustomViewHidden()
                    callback = null
                }
            }
            loadUrl(url)
        }
    }
    BackHandler(enabled = fullscreen != null) { web.webChromeClient?.onHideCustomView() }
    DisposableEffect(web) {
        onDispose {
            active = false
            callback?.onCustomViewHidden()
            web.stopLoading()
            (web.parent as? ViewGroup)?.removeView(web)
            web.destroy()
        }
    }
    LaunchedEffect(web) {
        while (active) {
            delay(2000)
            if (!edit) web.evaluateJavascript(script) { value ->
                if (value == null || value == "null" || value.length > 64) return@evaluateJavascript
                val times = runCatching { JSONArray(value) }.getOrNull()
                val ms = times?.optLong(0) ?: 0L
                val duration = times?.optLong(1) ?: 0L
                if (active && !edit && duration in 1..864000000L && ms in 1000..duration && ms != position) {
                    position = ms
                    save(ms)
                }
            }
        }
    }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = back) { Text("返回") }
                Text(video.episodeName + " · " + playTime(position), Modifier.weight(1f), maxLines = 1)
                TextButton(onClick = { input = playTime(position); edit = true }) { Text("记进度") }
                TextButton(onClick = { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } }) {
                    Text("浏览器")
                }
            }
            AndroidView(factory = { web }, modifier = Modifier.fillMaxSize())
        }
        fullscreen?.let { custom -> AndroidView(factory = { custom }, modifier = Modifier.fillMaxSize()) }
    }
    if (edit) {
        val parts = input.trim().replace('：', ':').split(':')
        val mins = parts.firstOrNull()?.toLongOrNull()
        val secs = parts.lastOrNull()?.toLongOrNull()
        val ms = if (parts.size == 2 && mins != null && mins in 0..14399 && secs != null && secs in 0..59)
            (mins * 60 + secs) * 1000 else 0L
        AlertDialog(onDismissRequest = { edit = false }, title = { Text("记录 " + video.episodeName) },
            text = {
                Column {
                    Text("原站无法自动记录或用浏览器观看时，可手动填写进度。")
                    OutlinedTextField(input, { input = it }, singleLine = true, label = { Text("分钟:秒") })
                }
            },
            confirmButton = {
                TextButton(enabled = ms > 0, onClick = { position = ms; save(ms); edit = false }) { Text("保存") }
            },
            dismissButton = { TextButton(onClick = { edit = false }) { Text("取消") } })
    }
}
