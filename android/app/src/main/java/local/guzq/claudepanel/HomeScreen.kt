@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package local.guzq.claudepanel

import android.text.format.DateUtils
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun HomeScreen(
    vm: AppViewModel,
    onOpenTerminal: () -> Unit,
    onOpenSession: () -> Unit
) {
    var tabIndex by rememberSaveable { mutableStateOf(0) }

    val openSession: (SessionSummary) -> Unit = { session ->
        vm.openSession(session)
        onOpenSession()
    }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(
                            "Claude 面板",
                            fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                        Text(
                            "Parallels · macOS VM",
                            fontSize = 10.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                },
                actions = {
                    ConnectionBadge(vm)
                    IconButton(onClick = { vm.refresh() }) {
                        Icon(Icons.Outlined.Refresh, contentDescription = "刷新")
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = MaterialTheme.colorScheme.background
                )
            )
        },
        bottomBar = {
            NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
                NavigationBarItem(
                    selected = tabIndex == 0,
                    onClick = { tabIndex = 0 },
                    icon = { Icon(Icons.Outlined.Terminal, contentDescription = null) },
                    label = { Text("工作区") }
                )
                NavigationBarItem(
                    selected = tabIndex == 1,
                    onClick = { tabIndex = 1 },
                    icon = { Icon(Icons.Outlined.Folder, contentDescription = null) },
                    label = { Text("会话") }
                )
                NavigationBarItem(
                    selected = tabIndex == 2,
                    onClick = { tabIndex = 2 },
                    icon = { Icon(Icons.Outlined.FolderOpen, contentDescription = null) },
                    label = { Text("文件") }
                )
                NavigationBarItem(
                    selected = tabIndex == 3,
                    onClick = { tabIndex = 3 },
                    icon = { Icon(Icons.Outlined.Settings, contentDescription = null) },
                    label = { Text("设置") }
                )
            }
        }
    ) { padding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            when (tabIndex) {
                0 -> WorkspaceTab(vm, onOpenTerminal, openSession)
                1 -> SessionsTab(vm, openSession)
                2 -> FilesScreen(vm, onOpenTerminal)
                else -> SettingsTab(vm)
            }
        }
    }
}

@Composable
private fun ConnectionBadge(vm: AppViewModel) {
    val color = when {
        vm.token.isBlank() -> MaterialTheme.colorScheme.outline
        vm.healthy == true -> Color(0xFF4CC38A)
        vm.healthy == false -> MaterialTheme.colorScheme.error
        else -> MaterialTheme.colorScheme.outline
    }
    val label = when {
        vm.token.isBlank() -> "未配置"
        vm.healthy == true -> "已连接"
        vm.healthy == false -> "未连接"
        else -> "连接中"
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.padding(end = 2.dp)
    ) {
        Box(Modifier.size(7.dp).background(color, CircleShape))
        Spacer(Modifier.width(5.dp))
        Text(
            label,
            fontSize = 10.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun WorkspaceTab(
    vm: AppViewModel,
    onOpenTerminal: () -> Unit,
    onOpenSession: (SessionSummary) -> Unit
) {
    var cwd by remember(vm.defaultCwd) { mutableStateOf(vm.defaultCwd) }
    var skip by remember(vm.skipPermissions) { mutableStateOf(vm.skipPermissions) }
    var resumeId by remember { mutableStateOf("") }
    var resumeError by remember { mutableStateOf<String?>(null) }

    fun open(mode: String) {
        val path = cwd.trim()
        if (path.isEmpty()) return
        vm.rememberLaunch(path, skip)
        vm.launchTerminal(
            TerminalRequest(
                mode = mode,
                cwd = path,
                resumeId = resumeId.trim().ifBlank { null },
                title = when (mode) {
                    "continue" -> "继续会话"
                    "resume" -> "恢复会话"
                    else -> "新会话"
                },
                skip = skip
            )
        )
        onOpenTerminal()
    }

    val resumeSpecified: () -> Unit = {
        val id = resumeId.trim()
        resumeError = null
        if (id.isEmpty()) {
            resumeError = "请输入会话 ID"
        } else {
            val session = vm.sessions.find { it.id == id }
            if (session != null) {
                onOpenSession(session)
            } else {
                resumeError = "找不到该会话，请从会话列表中选择"
            }
        }
    }

    val continueRecent: () -> Unit = {
        val targetCwd = cwd.trim()
        val latest = vm.sessions.firstOrNull { it.cwd == targetCwd }
        if (latest != null) {
            onOpenSession(latest)
        } else {
            open("continue")
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        if (!vm.error.isNullOrBlank()) {
            Text(
                vm.error.orEmpty(),
                color = MaterialTheme.colorScheme.error,
                fontSize = 11.sp
            )
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
        ) {
            Column(
                modifier = Modifier.padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    "启动 Claude 会话",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    "通过 claude-bridge 连接你的 Claude Code 工作区。",
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                OutlinedTextField(
                    value = cwd,
                    onValueChange = { cwd = it },
                    label = { Text("工作目录（VM 路径）") },
                    supportingText = {
                        Text(
                            "共享目录示例：/Volumes/My Shared Files/Home/项目",
                            fontSize = 9.sp
                        )
                    },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("跳过权限", fontSize = 12.sp)
                        Text(
                            "--dangerously-skip-permissions",
                            fontSize = 9.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Switch(checked = skip, onCheckedChange = { skip = it })
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = { open("new") },
                        modifier = Modifier.weight(1f)
                    ) {
                        Icon(Icons.Outlined.PlayArrow, contentDescription = null)
                        Spacer(Modifier.width(5.dp))
                        Text("新会话")
                    }
                    OutlinedButton(
                        onClick = continueRecent,
                        modifier = Modifier.weight(1f)
                    ) {
                        Icon(Icons.Outlined.History, contentDescription = null)
                        Spacer(Modifier.width(5.dp))
                        Text("继续最近")
                    }
                }

                OutlinedTextField(
                    value = resumeId,
                    onValueChange = {
                        resumeId = it
                        resumeError = null
                    },
                    label = { Text("恢复会话 ID（可选）") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                if (resumeError != null) {
                    Text(
                        resumeError.orEmpty(),
                        fontSize = 10.sp,
                        color = MaterialTheme.colorScheme.error
                    )
                }
                OutlinedButton(
                    onClick = resumeSpecified,
                    enabled = resumeId.isNotBlank() && cwd.isNotBlank(),
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Outlined.PlayArrow, contentDescription = null)
                    Spacer(Modifier.width(5.dp))
                    Text("恢复指定会话")
                }
            }
        }

        Text(
            "最近会话",
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold
        )
        if (vm.loading && vm.sessions.isEmpty()) {
            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
        } else if (vm.sessions.isEmpty()) {
            Text(
                "暂无会话。可以在设置中检查连接，或先在 Mac 面板创建一个会话。",
                fontSize = 10.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        } else {
            vm.sessions.take(10).forEach { session ->
                SessionRow(session) {
                    onOpenSession(session)
                }
            }
        }
    }
}

@Composable
private fun SessionsTab(vm: AppViewModel, onOpenSession: (SessionSummary) -> Unit) {
    LaunchedEffect(Unit) {
        vm.refresh()
    }
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        item {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Text(
                    "会话",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f)
                )
                if (vm.loading) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp
                    )
                }
            }
        }
        item {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                item {
                    FilterChip(
                        selected = vm.selectedProject == null,
                        onClick = { vm.selectProject(null) },
                        label = { Text("全部", fontSize = 11.sp) }
                    )
                }
                items(vm.projects) { project ->
                    FilterChip(
                        selected = vm.selectedProject == project.path,
                        onClick = { vm.selectProject(project.path) },
                        label = {
                            Text(
                                project.name,
                                fontSize = 11.sp,
                                maxLines = 1
                            )
                        }
                    )
                }
            }
        }
        if (!vm.error.isNullOrBlank()) {
            item {
                Text(
                    vm.error.orEmpty(),
                    color = MaterialTheme.colorScheme.error,
                    fontSize = 11.sp
                )
            }
        }
        if (vm.sessions.isEmpty()) {
            item {
                Text(
                    "这个范围下没有会话",
                    fontSize = 11.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(vertical = 20.dp)
                )
            }
        } else {
            items(vm.sessions) { session ->
                SessionRow(session) {
                    onOpenSession(session)
                }
            }
        }
    }
}

@Composable
private fun SessionRow(session: SessionSummary, onClick: () -> Unit) {    Card(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(
            modifier = Modifier.padding(12.dp),
            verticalAlignment = Alignment.Top
        ) {
            Box(
                modifier = Modifier
                    .padding(top = 5.dp)
                    .size(7.dp)
                    .background(
                        if (session.active == true) Color(0xFF4CC38A)
                        else MaterialTheme.colorScheme.outline,
                        CircleShape
                    )
            )
            Spacer(Modifier.width(9.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        session.titleForDisplay(),
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                    Text(
                        relativeTime(session.updated),
                        fontSize = 9.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Spacer(Modifier.height(3.dp))
                val detail = buildList {
                    session.cwd?.trimEnd('/')?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
                        ?.let { add(it) }
                    if (session.messages > 0) add("${session.messages} 条")
                    shortModel(session.model)?.let { add(it) }
                    session.branch.takeIf { it.isNotBlank() }?.let { add(it) }
                }.joinToString(" · ")
                Text(
                    detail,
                    fontSize = 9.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (session.active == true) {
                    Spacer(Modifier.height(4.dp))
                    val source = session.activeEntrypoint?.let(::entrypointLabel)
                    Text(
                        if (source != null) "运行中 · $source" else "运行中",
                        fontSize = 9.sp,
                        color = Color(0xFF4CC38A)
                    )
                }
            }
        }
    }
}

@Composable
private fun SettingsTab(vm: AppViewModel) {
    var baseUrl by remember { mutableStateOf(vm.baseUrl) }
    var token by remember { mutableStateOf(vm.token) }
    var cwd by remember { mutableStateOf(vm.defaultCwd) }
    var skip by remember { mutableStateOf(vm.skipPermissions) }
    var showToken by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Card(
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
        ) {
            Column(
                modifier = Modifier.padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Text(
                    "Bridge 连接",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold
                )
                Text(
                    "Mac 上运行 claude-bridge，手机通过 HTTPS 连接。",
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                OutlinedTextField(
                    value = baseUrl,
                    onValueChange = { baseUrl = it },
                    label = { Text("Bridge 地址") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = token,
                    onValueChange = { token = it },
                    label = { Text("Token") },
                    singleLine = true,
                    visualTransformation = if (showToken) VisualTransformation.None
                    else PasswordVisualTransformation(),
                    modifier = Modifier.fillMaxWidth()
                )
                TextButton(onClick = { showToken = !showToken }) {
                    Text(if (showToken) "隐藏 Token" else "显示 Token", fontSize = 10.sp)
                }
                OutlinedTextField(
                    value = cwd,
                    onValueChange = { cwd = it },
                    label = { Text("默认工作目录") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("默认跳过权限", fontSize = 12.sp)
                        Text(
                            "--dangerously-skip-permissions",
                            fontSize = 9.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Switch(checked = skip, onCheckedChange = { skip = it })
                }

                Button(
                    onClick = { vm.saveSettings(baseUrl, token, cwd, skip) },
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Text("保存并测试连接")
                }
            }
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
        ) {
            Row(
                modifier = Modifier.padding(14.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                val color = when {
                    vm.token.isBlank() -> MaterialTheme.colorScheme.outline
                    vm.healthy == true -> Color(0xFF4CC38A)
                    vm.healthy == false -> MaterialTheme.colorScheme.error
                    else -> MaterialTheme.colorScheme.outline
                }
                Box(Modifier.size(8.dp).background(color, CircleShape))
                Spacer(Modifier.width(8.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        when {
                            vm.token.isBlank() -> "尚未配置 Token"
                            vm.healthy == true -> "已连接 Bridge"
                            vm.healthy == false -> "连接失败"
                            else -> "等待连接"
                        },
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium
                    )
                    Text(vm.error ?: vm.baseUrl, fontSize = 9.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (vm.loading) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                }
            }
        }

        Card(
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
        ) {
            Column(
                modifier = Modifier.padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Text("地址提示", fontSize = 12.sp, fontWeight = FontWeight.Medium)
                Text(
                    "局域网：https://192.168.1.100:18787",
                    fontSize = 9.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    "外网：https://YOUR_FRP_HOST:19966",
                    fontSize = 9.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    "Token 位于 Mac 的 ~/.claude-panel-bridge/token",
                    fontSize = 9.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Text(
                    "Claude 面板 Android 0.1.0",
                    fontSize = 9.5.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

private fun relativeTime(epochSeconds: Double): String {
    if (epochSeconds <= 0.0) return ""
    return DateUtils.getRelativeTimeSpanString(
        (epochSeconds * 1000).toLong(),
        System.currentTimeMillis(),
        DateUtils.MINUTE_IN_MILLIS
    ).toString()
}

private fun shortModel(model: String): String? {
    if (model.isBlank()) return null
    val lower = model.lowercase()
    return when {
        "opus" in lower -> "Opus"
        "sonnet" in lower -> "Sonnet"
        "haiku" in lower -> "Haiku"
        else -> model.take(14)
    }
}
