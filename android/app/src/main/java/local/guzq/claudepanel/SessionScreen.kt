@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package local.guzq.claudepanel

import android.app.Activity
import android.net.Uri
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.webkit.WebView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.outlined.AttachFile
import androidx.compose.material.icons.outlined.Build
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private const val MODE_CHAT = "chat"
private const val MODE_TERMINAL = "terminal"

@Composable
fun SessionScreen(vm: AppViewModel, onBack: () -> Unit) {
    val target = vm.sessionTarget
    if (target == null) {
        Scaffold(containerColor = MaterialTheme.colorScheme.background) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    .padding(24.dp),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("没有可显示的会话", fontSize = 14.sp)
                TextButton(onClick = onBack) { Text("返回") }
            }
        }
        return
    }

    val context = LocalContext.current
    val activity = context as? Activity
    var mode by rememberSaveable(target.file) { mutableStateOf(MODE_CHAT) }
    var terminalStarted by rememberSaveable(target.file) { mutableStateOf(false) }
    var forceTerminal by remember { mutableStateOf(false) }
    var confirmActive by remember { mutableStateOf(false) }
    var confirmLeave by remember { mutableStateOf(false) }
    var webView by remember { mutableStateOf<WebView?>(null) }
    var webViewDestroyed by remember { mutableStateOf(false) }
    var input by rememberSaveable(target.file) { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    var socketReady by remember { mutableStateOf(false) }
    var livePrompt by remember { mutableStateOf<String?>(null) }
    var liveText by remember { mutableStateOf("") }
    var liveTools by remember { mutableStateOf<List<LiveTool>>(emptyList()) }
    var chatError by remember { mutableStateOf<String?>(null) }
    var awaitingRefresh by remember { mutableStateOf(false) }
    var lastPrompt by remember { mutableStateOf("") }
    var attaching by remember { mutableStateOf(false) }
    var attachUri by remember { mutableStateOf<Uri?>(null) }
    var attachName by remember { mutableStateOf("") }
    var attachTarget by remember { mutableStateOf<String?>(null) }
    val attachScope = rememberCoroutineScope()
    val attachPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri ->
        if (uri != null) {
            attachUri = uri
            attachName = vm.attachmentDisplayName(uri)
            attachTarget = vm.hostProjectDir(target.cwd) ?: "/Users/YOUR_USER"
        }
    }

    val request = remember(target, forceTerminal) {
        vm.terminalRequestFor(target, forceTerminal)
    }
    val wsUrl = remember(target, vm.baseUrl, forceTerminal) { vm.terminalWsUrl(request) }

    val chatListener = remember(target.file) {
        object : ChatSocket.Listener {
            override fun onReady() {
                socketReady = true
            }

            override fun onStart(model: String?) = Unit

            override fun onDelta(text: String) {
                liveText += text
            }

            override fun onAssistantText(text: String) {
                liveText += text
            }

            override fun onTool(name: String, summary: String) {
                liveTools = liveTools + LiveTool(name, summary)
            }

            override fun onResult(ok: Boolean, text: String) {
                if (!ok) {
                    chatError = text.ifBlank { "执行失败" }
                } else if (liveText.isBlank() && text.isNotBlank()) {
                    liveText = text
                }
            }

            override fun onTurnEnd() {
                sending = false
                awaitingRefresh = true
                vm.refreshTimeline()
            }

            override fun onCancelled() {
                sending = false
                if (input.isBlank()) input = lastPrompt
                livePrompt = null
                liveText = ""
                liveTools = emptyList()
                chatError = "已停止"
                awaitingRefresh = true
                vm.refreshTimeline()
            }

            override fun onError(message: String) {
                if (sending && input.isBlank()) input = lastPrompt
                sending = false
                livePrompt = null
                liveText = ""
                liveTools = emptyList()
                chatError = message
            }

            override fun onClosed() {
                socketReady = false
                if (sending) {
                    sending = false
                    if (chatError == null) chatError = "连接已断开"
                }
            }
        }
    }

    val chatSocket = remember(target.file, vm.baseUrl, vm.token) {
        ChatSocket(
            context = context,
            baseUrl = vm.baseUrl,
            token = vm.token,
            file = target.file,
            cwd = target.cwd,
            skip = target.skip,
            listener = chatListener
        )
    }

    DisposableEffect(chatSocket) {
        chatSocket.connect()
        onDispose { chatSocket.close() }
    }

    LaunchedEffect(vm.timelineRevision) {
        if (awaitingRefresh && !vm.timelineLoading) {
            if (vm.timelineError == null) {
                livePrompt = null
                liveText = ""
                liveTools = emptyList()
            }
            awaitingRefresh = false
        }
    }

    val destroyWebView: () -> Unit = {
        val view = webView
        if (!webViewDestroyed && view != null) {
            webViewDestroyed = true
            view.evaluateJavascript("window.closeTerminal()", null)
            view.destroy()
            webView = null
        }
    }

    val startTerminal: (Boolean) -> Unit = { force ->
        forceTerminal = force
        webViewDestroyed = false
        terminalStarted = true
        mode = MODE_TERMINAL
    }

    val stopTerminal: () -> Unit = {
        webView?.evaluateJavascript("window.closeTerminal()", null)
        terminalStarted = false
        mode = MODE_CHAT
        vm.refreshTimeline()
    }

    val hideKeyboard: () -> Unit = {
        val view = webView
        if (view != null) {
            view.clearFocus()
            val imm = context.getSystemService(InputMethodManager::class.java)
            imm?.hideSoftInputFromWindow(view.windowToken, 0)
        }
    }

    val requestBack: () -> Unit = {
        if (terminalStarted) confirmLeave = true else onBack()
    }

    BackHandler { requestBack() }

    DisposableEffect(terminalStarted) {
        if (terminalStarted) {
            activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (!terminalStarted) {
                destroyWebView()
            }
        }
    }

    DisposableEffect(Unit) {
        onDispose { destroyWebView() }
    }

    LaunchedEffect(mode, terminalStarted, vm.timeline?.active) {
        val shouldPoll = mode == MODE_CHAT &&
            (terminalStarted || vm.timeline?.active == true)
        if (shouldPoll) {
            while (true) {
                delay(if (terminalStarted) 6000 else 4000)
                vm.refreshTimelineQuietly()
            }
        }
    }

    val targetSummary = vm.sessions.find { it.id == target.sessionId }
    val sessionActive = vm.timeline?.active ?: targetSummary?.active ?: false
    val activeSource = entrypointLabel(
        vm.timeline?.activeEntrypoint ?: targetSummary?.activeEntrypoint
    )

    if (confirmActive) {
        AlertDialog(
            onDismissRequest = { confirmActive = false },
            title = { Text("会话正在运行") },
            text = {
                Text(
                    "该会话正在运行" +
                        (if (activeSource != null) "（$activeSource）" else "") +
                        "。打开终端会再启动一个进程，并与原进程共用同一份会话记录，" +
                        "可能产生冲突；建议先关闭原面板。"
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    confirmActive = false
                    startTerminal(true)
                }) { Text("仍在终端打开") }
            },
            dismissButton = {
                TextButton(onClick = { confirmActive = false }) { Text("取消") }
            }
        )
    }

    if (confirmLeave) {
        AlertDialog(
            onDismissRequest = { confirmLeave = false },
            title = { Text("终端仍在运行") },
            text = { Text("返回会结束当前终端会话，未发送的内容会丢失。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmLeave = false
                    destroyWebView()
                    onBack()
                }) { Text("结束并返回") }
            },
            dismissButton = {
                TextButton(onClick = { confirmLeave = false }) { Text("取消") }
            }
        )
    }

    val pendingUri = attachUri
    val pendingTarget = attachTarget
    val pendingName = attachName
    if (pendingUri != null && pendingTarget != null) {
        RemoteFolderPickerDialog(
            appVm = vm,
            initialProjectPath = pendingTarget,
            recentProjects = vm.recentProjectDirs(),
            fileName = pendingName,
            onDismiss = {
                attachUri = null
                attachTarget = null
            },
            onConfirm = { hostDir ->
                attachUri = null
                attachTarget = null
                attaching = true
                chatError = null
                attachScope.launch {
                    try {
                        val result = vm.uploadAttachment(pendingUri, hostDir, pendingName)
                        val path = result.vmPath ?: result.path
                        input = if (input.isBlank()) "$path "
                        else input.trimEnd() + " " + path + " "
                    } catch (exception: Exception) {
                        chatError = "附件上传失败：${exception.message ?: "未知错误"}"
                    } finally {
                        attaching = false
                    }
                }
            }
        )
    }

    val openTerminal: () -> Unit = {
        if (terminalStarted) {
            mode = MODE_TERMINAL
        } else if (sessionActive) {
            confirmActive = true
        } else {
            startTerminal(false)
        }
    }

    val headerTitle = vm.timeline?.displayTitle?.takeIf { it.isNotBlank() }
        ?: target.title

    val canChat = socketReady && !sending && vm.timeline?.active != true && !terminalStarted
    val sendMessage: () -> Unit = {
        val text = input.trim()
        if (text.isNotEmpty() && canChat) {
            input = ""
            chatError = null
            sending = true
            livePrompt = text
            lastPrompt = text
            liveText = ""
            liveTools = emptyList()
            chatSocket.sendPrompt(text)
        }
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            Column(Modifier.background(MaterialTheme.colorScheme.background)) {
                TopAppBar(
                    title = {
                        Column {
                            Text(
                                headerTitle,
                                fontSize = 14.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                if (mode == MODE_TERMINAL) "VM Claude · 终端" else "VM Claude · 对话",
                                fontSize = 9.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    },
                    navigationIcon = {
                        IconButton(onClick = requestBack) {
                            Icon(
                                Icons.AutoMirrored.Outlined.ArrowBack,
                                contentDescription = "返回"
                            )
                        }
                    },
                    actions = {
                        if (mode == MODE_CHAT) {
                            IconButton(onClick = { vm.refreshTimeline() }) {
                                Icon(Icons.Outlined.Refresh, contentDescription = "刷新")
                            }
                        } else {
                            TextButton(onClick = stopTerminal) {
                                Text("断开", fontSize = 11.sp)
                            }
                        }
                    },
                    colors = TopAppBarDefaults.topAppBarColors(
                        containerColor = MaterialTheme.colorScheme.background
                    )
                )
                ModeSwitch(
                    mode = mode,
                    onChat = {
                        if (mode == MODE_TERMINAL) {
                            hideKeyboard()
                            mode = MODE_CHAT
                            if (terminalStarted) vm.refreshTimeline()
                        }
                    },
                    onTerminal = openTerminal
                )
            }
        }
    ) { padding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            if (terminalStarted) {
                TerminalWebView(
                    wsUrl = wsUrl,
                    token = vm.token,
                    title = headerTitle,
                    modifier = Modifier
                        .fillMaxSize()
                        .imePadding()
                        .alpha(if (mode == MODE_TERMINAL) 1f else 0f),
                    onCreated = { webView = it }
                )
            }
            if (mode == MODE_CHAT) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(MaterialTheme.colorScheme.background)
                        .imePadding()
                ) {
                    ConversationPane(
                        vm = vm,
                        livePrompt = livePrompt,
                        liveText = liveText,
                        liveTools = liveTools,
                        sending = sending,
                        error = chatError,
                        modifier = Modifier.weight(1f)
                    )
                    ChatComposer(
                        input = input,
                        onInputChange = { input = it },
                        enabled = canChat,
                        sending = sending,
                        active = vm.timeline?.active == true || terminalStarted,
                        terminalRunning = terminalStarted,
                        connecting = !socketReady,
                        onSend = sendMessage,
                        onCancel = { chatSocket.cancel() },
                        onAttach = { attachPicker.launch(arrayOf("*/*")) },
                        attaching = attaching,
                        attachEnabled = vm.token.isNotBlank()
                    )
                }
            }
        }
    }
}

@Composable
private fun ModeSwitch(mode: String, onChat: () -> Unit, onTerminal: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .padding(bottom = 8.dp)
            .background(
                MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f),
                RoundedCornerShape(12.dp)
            )
            .padding(3.dp)
    ) {
        ModePill("对话", mode == MODE_CHAT, Modifier.weight(1f), onChat)
        ModePill("终端", mode == MODE_TERMINAL, Modifier.weight(1f), onTerminal)
    }
}

@Composable
private fun ModePill(
    label: String,
    selected: Boolean,
    modifier: Modifier,
    onClick: () -> Unit
) {
    Box(
        modifier = modifier
            .height(34.dp)
            .background(
                if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.22f)
                else Color.Transparent,
                RoundedCornerShape(9.dp)
            )
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Text(
            label,
            fontSize = 12.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) MaterialTheme.colorScheme.primary
            else MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun ConversationPane(
    vm: AppViewModel,
    livePrompt: String?,
    liveText: String,
    liveTools: List<LiveTool>,
    sending: Boolean,
    error: String?,
    modifier: Modifier
) {
    val timeline = vm.timeline
    val nodes = timeline?.nodes.orEmpty()
    val listState = rememberLazyListState()
    var didScroll by remember(timeline?.file) { mutableStateOf(false) }

    LaunchedEffect(timeline?.file, nodes.size) {
        if (!didScroll && nodes.isNotEmpty()) {
            listState.scrollToItem(nodes.size)
            didScroll = true
        }
    }

    LaunchedEffect(nodes.size, liveText.length, liveTools.size, livePrompt) {
        delay(60)
        val info = listState.layoutInfo
        val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
        if (info.totalItemsCount > 0 && (last < 0 || last >= info.totalItemsCount - 4)) {
            listState.scrollToItem(info.totalItemsCount - 1)
        }
    }

    Box(modifier) {
        when {
            vm.timelineLoading && timeline == null -> LoadingState()
            vm.timelineError != null && timeline == null ->
                ErrorState(vm.timelineError.orEmpty(), vm::refreshTimeline)
            nodes.isEmpty() && livePrompt == null && liveText.isBlank() &&
                liveTools.isEmpty() && !sending && error == null -> EmptyState()
            else -> LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = 10.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                item(key = "meta") { MetaBar(timeline) }
                itemsIndexed(nodes, key = { index, node -> "${node.id}-$index" }) { _, node ->
                    TimelineNodeView(node)
                }
                if (livePrompt != null) {
                    item(key = "live-user") {
                        UserBubble(
                            TimelineNode(
                                id = "live-user",
                                kind = "user",
                                role = "user",
                                text = livePrompt
                            )
                        )
                    }
                }
                if (sending || liveText.isNotBlank() || liveTools.isNotEmpty()) {
                    item(key = "live-assistant") {
                        LiveAssistantBubble(liveText, liveTools, sending)
                    }
                }
                if (error != null) {
                    item(key = "live-error") { InlineError(error) }
                }
                item(key = "end") { EndBar(timeline) }
            }
        }

        if (vm.timelineLoading && timeline != null) {
            LinearProgressIndicator(
                modifier = Modifier
                    .fillMaxWidth()
                    .align(Alignment.TopCenter)
                    .height(2.dp)
            )
        }
    }
}

@Composable
private fun LoadingState() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator(Modifier.size(26.dp), strokeWidth = 2.dp)
            Spacer(Modifier.height(10.dp))
            Text("加载会话…", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(24.dp)
        ) {
            Text(
                message,
                fontSize = 12.sp,
                color = MaterialTheme.colorScheme.error
            )
            TextButton(onClick = onRetry) { Text("重试") }
        }
    }
}

@Composable
private fun EmptyState() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text("这个会话还没有消息", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun MetaBar(timeline: TimelineResponse?) {
    if (timeline == null) return
    val parts = buildList {
        add("${timeline.messages} 条消息")
        displayModel(timeline.model)?.let(::add)
        timeline.branch.takeIf { it.isNotBlank() }?.let { add("分支 $it") }
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (timeline.active == true) {
            Box(Modifier.size(6.dp).background(Color(0xFF4CC38A), CircleShape))
            Spacer(Modifier.width(5.dp))
            Text("运行中", fontSize = 10.sp, color = Color(0xFF4CC38A))
            Spacer(Modifier.width(10.dp))
        }
        Text(
            parts.joinToString(" · "),
            fontSize = 10.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun EndBar(timeline: TimelineResponse?) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        if (timeline?.truncated == true) {
            Text(
                "仅显示最近 2000 条节点",
                fontSize = 9.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(4.dp))
        }
        Text(
            "对话与终端共享同一会话记录",
            fontSize = 9.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.75f)
        )
    }
}

@Composable
private fun TimelineNodeView(node: TimelineNode) {
    when (node.kind) {
        "user" -> UserBubble(node)
        "assistant" -> AssistantBubble(node)
        "tool" -> ToolRow(node)
        "compact" -> CompactDivider()
        else -> if (node.text.isNotBlank()) AssistantBubble(node)
    }
}

@Composable
private fun UserBubble(node: TimelineNode) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        Column(horizontalAlignment = Alignment.End) {
            Surface(
                color = MaterialTheme.colorScheme.primary.copy(alpha = 0.18f),
                shape = RoundedCornerShape(16.dp, 4.dp, 16.dp, 16.dp),
                modifier = Modifier.widthIn(max = 320.dp)
            ) {
                SelectionContainer {
                    Text(
                        node.text,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        fontSize = 13.5.sp,
                        lineHeight = 20.sp,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                }
            }
            val time = formatTime(node.timestamp)
            if (time.isNotBlank()) {
                Text(
                    time,
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f),
                    modifier = Modifier.padding(top = 3.dp, end = 4.dp)
                )
            }
        }
    }
}

@Composable
private fun AssistantBubble(node: TimelineNode) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Start) {
        Column(modifier = Modifier.widthIn(max = 340.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier
                        .size(20.dp)
                        .background(
                            MaterialTheme.colorScheme.primary.copy(alpha = 0.25f),
                            CircleShape
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        "C",
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
                Spacer(Modifier.width(6.dp))
                Text(
                    "Claude",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                val time = formatTime(node.timestamp)
                if (time.isNotBlank()) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        time,
                        fontSize = 9.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f)
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
            Surface(
                color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f),
                shape = RoundedCornerShape(4.dp, 16.dp, 16.dp, 16.dp)
            ) {
                MarkdownText(
                    text = node.text,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp)
                )
            }
        }
    }
}

@Composable
private fun ToolRow(node: TimelineNode) {
    var expanded by remember(node.id) { mutableStateOf(false) }
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.32f),
        shape = RoundedCornerShape(10.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Column(
            modifier = Modifier
                .clickable { expanded = !expanded }
                .padding(horizontal = 10.dp, vertical = 8.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    Icons.Outlined.Build,
                    contentDescription = null,
                    modifier = Modifier.size(13.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Spacer(Modifier.width(5.dp))
                Text(
                    node.toolName.ifBlank { "工具" },
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurface
                )
                Spacer(Modifier.weight(1f))
                if (node.toolSummary.isNotBlank()) {
                    Text(
                        if (expanded) "收起" else "展开",
                        fontSize = 9.sp,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
            }
            if (node.toolSummary.isNotBlank()) {
                Text(
                    node.toolSummary,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 10.sp,
                    lineHeight = 15.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = if (expanded) Int.MAX_VALUE else 3,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp)
                )
            }
        }
    }
}

@Composable
private fun LiveAssistantBubble(
    text: String,
    tools: List<LiveTool>,
    sending: Boolean
) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Start) {
        Column(modifier = Modifier.widthIn(max = 340.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    modifier = Modifier
                        .size(20.dp)
                        .background(
                            MaterialTheme.colorScheme.primary.copy(alpha = 0.25f),
                            CircleShape
                        ),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        "C",
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
                Spacer(Modifier.width(6.dp))
                Text(
                    "Claude",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Medium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                if (sending) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "正在回复…",
                        fontSize = 9.sp,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
            tools.forEachIndexed { index, tool ->
                ToolRow(
                    TimelineNode(
                        id = "live-tool-$index",
                        kind = "tool",
                        role = "tool",
                        toolName = tool.name,
                        toolSummary = tool.summary
                    )
                )
                Spacer(Modifier.height(6.dp))
            }
            if (text.isNotBlank() || sending) {
                Surface(
                    color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f),
                    shape = RoundedCornerShape(4.dp, 16.dp, 16.dp, 16.dp)
                ) {
                    Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
                        if (text.isNotBlank()) {
                            MarkdownText(text + if (sending) " ▍" else "")
                        } else {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(12.dp),
                                    strokeWidth = 1.5.dp
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(
                                    "思考中…",
                                    fontSize = 11.sp,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun InlineError(message: String) {
    Surface(
        color = MaterialTheme.colorScheme.errorContainer,
        shape = RoundedCornerShape(8.dp),
        modifier = Modifier.fillMaxWidth()
    ) {
        Text(
            message,
            fontSize = 11.sp,
            color = MaterialTheme.colorScheme.onErrorContainer,
            modifier = Modifier.padding(10.dp)
        )
    }
}

@Composable
private fun ChatComposer(
    input: String,
    onInputChange: (String) -> Unit,
    enabled: Boolean,
    sending: Boolean,
    active: Boolean,
    terminalRunning: Boolean,
    connecting: Boolean,
    onSend: () -> Unit,
    onCancel: () -> Unit,
    onAttach: () -> Unit,
    attaching: Boolean,
    attachEnabled: Boolean
) {
    Surface(
        color = MaterialTheme.colorScheme.surface,
        tonalElevation = 2.dp
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.Bottom
        ) {
            IconButton(
                onClick = onAttach,
                enabled = attachEnabled && !attaching
            ) {
                if (attaching) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp
                    )
                } else {
                    Icon(
                        Icons.Outlined.AttachFile,
                        contentDescription = "添加附件",
                        modifier = Modifier.size(20.dp)
                    )
                }
            }
            OutlinedTextField(
                value = input,
                onValueChange = onInputChange,
                modifier = Modifier.weight(1f),
                enabled = enabled,
                placeholder = {
                    Text(
                        when {
                            active -> {
                                if (terminalRunning) "终端运行中，请切到终端继续"
                                else "会话正在别处运行，只能查看"
                            }
                            connecting -> "正在连接桥接服务…"
                            sending -> "Claude 正在回复…"
                            else -> "输入消息，发送到当前会话"
                        },
                        fontSize = 12.sp
                    )
                },
                maxLines = 5,
                textStyle = TextStyle(
                    fontSize = 13.sp,
                    color = MaterialTheme.colorScheme.onSurface
                ),
                shape = RoundedCornerShape(20.dp)
            )
            Spacer(Modifier.width(8.dp))
            FilledIconButton(
                onClick = if (sending) onCancel else onSend,
                enabled = sending || (enabled && input.isNotBlank()),
                modifier = Modifier.size(44.dp),
                colors = if (sending) {
                    IconButtonDefaults.filledIconButtonColors(
                        containerColor = MaterialTheme.colorScheme.errorContainer,
                        contentColor = MaterialTheme.colorScheme.onErrorContainer
                    )
                } else {
                    IconButtonDefaults.filledIconButtonColors()
                }
            ) {
                if (sending) {
                    Icon(
                        Icons.Outlined.Stop,
                        contentDescription = "停止",
                        modifier = Modifier.size(20.dp)
                    )
                } else {
                    Icon(
                        Icons.AutoMirrored.Outlined.Send,
                        contentDescription = "发送",
                        modifier = Modifier.size(18.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun CompactDivider() {    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        HorizontalDivider(
            modifier = Modifier.weight(1f),
            color = MaterialTheme.colorScheme.outline.copy(alpha = 0.3f)
        )
        Text(
            "  会话压缩点  ",
            fontSize = 9.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        HorizontalDivider(
            modifier = Modifier.weight(1f),
            color = MaterialTheme.colorScheme.outline.copy(alpha = 0.3f)
        )
    }
}

@Composable
private fun MarkdownText(text: String, modifier: Modifier = Modifier) {
    val blocks = remember(text) { splitMarkdown(text) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        blocks.forEach { block ->
            if (block.code) {
                Surface(
                    color = Color(0xFF07090F),
                    shape = RoundedCornerShape(8.dp),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    SelectionContainer {
                        Text(
                            block.text,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 11.sp,
                            lineHeight = 16.sp,
                            color = Color(0xFFD5DAE5),
                            modifier = Modifier
                                .padding(10.dp)
                                .horizontalScroll(rememberScrollState())
                        )
                    }
                }
            } else {
                SelectionContainer {
                    Text(
                        inlineMarkdown(block.text),
                        fontSize = 13.5.sp,
                        lineHeight = 20.sp,
                        color = MaterialTheme.colorScheme.onSurface
                    )
                }
            }
        }
    }
}

private data class MarkdownBlock(val text: String, val code: Boolean)

private data class LiveTool(val name: String, val summary: String)

private fun splitMarkdown(text: String): List<MarkdownBlock> {
    val blocks = mutableListOf<MarkdownBlock>()
    val fence = Regex("```[^\\n]*\\n([\\s\\S]*?)```")
    var cursor = 0
    for (match in fence.findAll(text)) {
        if (match.range.first > cursor) {
            val part = text.substring(cursor, match.range.first).trim()
            if (part.isNotEmpty()) blocks += MarkdownBlock(part, false)
        }
        val code = match.groupValues[1].trimEnd()
        if (code.isNotEmpty()) blocks += MarkdownBlock(code, true)
        cursor = match.range.last + 1
    }
    if (cursor < text.length) {
        val rest = text.substring(cursor).trim()
        if (rest.isNotEmpty()) blocks += MarkdownBlock(rest, false)
    }
    if (blocks.isEmpty()) blocks += MarkdownBlock(text, false)
    return blocks
}

@Composable
private fun inlineMarkdown(text: String): AnnotatedString {
    val codeBackground = MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)
    return remember(text, codeBackground) {
        buildAnnotatedString {
            val pattern = Regex("(`[^`\\n]+`|\\*\\*[^*\\n]+\\*\\*)")
            var cursor = 0
            for (match in pattern.findAll(text)) {
                append(text.substring(cursor, match.range.first))
                val token = match.value
                when {
                    token.startsWith("`") -> withStyle(
                        SpanStyle(
                            fontFamily = FontFamily.Monospace,
                            background = codeBackground,
                            fontSize = 12.sp
                        )
                    ) { append(token.trim('`')) }
                    else -> withStyle(SpanStyle(fontWeight = FontWeight.Bold)) {
                        append(token.trim('*'))
                    }
                }
                cursor = match.range.last + 1
            }
            append(text.substring(cursor))
        }
    }
}

private fun displayModel(raw: String): String? {
    if (raw.isBlank()) return null
    val value = raw.lowercase()
    return when {
        value.contains("opus") -> "Opus"
        value.contains("sonnet") -> "Sonnet"
        value.contains("haiku") -> "Haiku"
        else -> raw
    }
}

private val timeFormatter: DateTimeFormatter =
    DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault())

private fun formatTime(raw: String?): String {
    if (raw.isNullOrBlank()) return ""
    return try {
        timeFormatter.format(OffsetDateTime.parse(raw).toInstant())
    } catch (_: Exception) {
        try {
            timeFormatter.format(Instant.parse(raw))
        } catch (_: Exception) {
            ""
        }
    }
}
