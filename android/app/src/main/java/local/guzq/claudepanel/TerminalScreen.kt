@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package local.guzq.claudepanel

import android.annotation.SuppressLint
import android.app.Activity
import android.graphics.Color as AndroidColor
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.SslErrorHandler
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import org.json.JSONObject

@Composable
fun TerminalScreen(vm: AppViewModel, onBack: () -> Unit) {
    val request = vm.terminalRequest
    val title = request?.title?.takeIf { it.isNotBlank() }
        ?: when (request?.mode) {
            "continue" -> "继续会话"
            "resume" -> "恢复会话"
            else -> "新会话"
        }

    val wsUrl = remember(request, vm.baseUrl) {
        request?.let { vm.terminalWsUrl(it) }
    }

    if (request == null || wsUrl == null) {
        Scaffold(containerColor = MaterialTheme.colorScheme.background) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(24.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("没有待打开的会话", fontSize = 14.sp)
                Button(onClick = onBack) { Text("返回") }
            }
        }
        return
    }

    if (vm.token.isBlank()) {
        Scaffold(containerColor = MaterialTheme.colorScheme.background) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(24.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("请先在设置中填写 Bridge Token", fontSize = 14.sp)
                Button(onClick = onBack) { Text("返回") }
            }
        }
        return
    }

    var webView by remember { mutableStateOf<WebView?>(null) }
    val activity = LocalContext.current as? Activity

    val close = {
        webView?.evaluateJavascript("window.closeTerminal()", null)
        onBack()
    }

    BackHandler { close() }

    DisposableEffect(Unit) {
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            webView?.evaluateJavascript("window.closeTerminal()", null)
            webView?.destroy()
            webView = null
        }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(
                            title,
                            fontSize = 14.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            "VM Claude · 终端",
                            fontSize = 9.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                },
                navigationIcon = {
                    IconButton(onClick = close) {
                        Icon(Icons.AutoMirrored.Outlined.ArrowBack, contentDescription = "返回")
                    }
                },
                actions = {
                    TextButton(onClick = close) {
                        Text("断开", fontSize = 11.sp)
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.background
                )
            )
        }
    ) { padding ->
        TerminalWebView(
            wsUrl = wsUrl,
            token = vm.token,
            title = title,
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .imePadding(),
            onCreated = { webView = it }
        )
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun TerminalWebView(
    wsUrl: String,
    token: String,
    title: String,
    modifier: Modifier,
    onCreated: (WebView) -> Unit
) {
    AndroidView(
        modifier = modifier,
        factory = { context ->
            WebView(context).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
                setBackgroundColor(AndroidColor.BLACK)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.allowFileAccess = true
                settings.allowContentAccess = false
                settings.mediaPlaybackRequiresUserGesture = false
                settings.setSupportZoom(false)
                settings.builtInZoomControls = false
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView, url: String?) {
                        super.onPageFinished(view, url)
                        val script = "window.startTerminal(" +
                            "${JSONObject.quote(wsUrl)}, " +
                            "${JSONObject.quote(token)}, " +
                            "${JSONObject.quote(title)})"
                        view.evaluateJavascript(script, null)
                    }

                    override fun onReceivedSslError(
                        view: WebView,
                        handler: SslErrorHandler,
                        error: android.net.http.SslError
                    ) {
                        // The bridge certificate is trusted by network_security_config.
                        // Fail closed if that ever stops matching.
                        handler.cancel()
                    }
                }
                loadUrl("file:///android_asset/terminal/index.html")
                onCreated(this)
            }
        }
    )
}
