package local.guzq.claudepanel

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Upload
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private const val TAB_LOCAL = 0
private const val TAB_REMOTE = 1

@Composable
fun FilesScreen(appVm: AppViewModel, onOpenTerminal: () -> Unit) {
    val vm: FilesViewModel = viewModel()
    val context = LocalContext.current
    var tab by rememberSaveable { mutableStateOf(TAB_LOCAL) }
    var showHidden by rememberSaveable { mutableStateOf(false) }
    var uploadNode by remember { mutableStateOf<LocalNode?>(null) }
    val picker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree()
    ) { uri ->
        if (uri != null) vm.setLocalTree(uri)
    }
    val settingsLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) {
        if (vm.hasSystemAccess()) {
            vm.useSystemStorage()
        } else {
            vm.notify("未获得所有文件访问权限")
        }
    }
    val legacyPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { result ->
        val granted = result[Manifest.permission.READ_EXTERNAL_STORAGE] == true
        if (!granted || !vm.useSystemStorage()) {
            vm.notify("未获得存储读取权限")
        }
    }
    val selectSystemStorage: () -> Unit = {
        when {
            vm.hasSystemAccess() -> vm.useSystemStorage()
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> {
                val intent = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:${context.packageName}")
                )
                try {
                    settingsLauncher.launch(intent)
                } catch (_: ActivityNotFoundException) {
                    settingsLauncher.launch(
                        Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)
                    )
                }
            }
            else -> legacyPermissionLauncher.launch(
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE
                )
            )
        }
    }

    LaunchedEffect(appVm.baseUrl, appVm.token) {
        vm.updateConnection(appVm.baseUrl, appVm.token)
    }
    LaunchedEffect(tab) {
        if (tab == TAB_REMOTE) vm.refreshRemote()
    }
    val recentDirs = remember(appVm.sessions) { sessionDirs(appVm.sessions) }

    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(Modifier.weight(1f)) {
                Text("文件", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Text(
                    "本机 ↔ 远程 Mac",
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            IconButton(onClick = { showHidden = !showHidden }) {
                Icon(
                    if (showHidden) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,
                    contentDescription = if (showHidden) "隐藏隐藏文件" else "显示隐藏文件"
                )
            }
            IconButton(onClick = {
                if (tab == TAB_LOCAL) vm.loadLocal() else vm.refreshRemote()
            }) {
                Icon(Icons.Outlined.Refresh, contentDescription = "刷新")
            }
        }

        FilesSwitch(tab) { tab = it }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
        ) {
            if (tab == TAB_LOCAL) {
                LocalPane(
                    vm,
                    showHidden = showHidden,
                    hasSystemAccess = vm.hasSystemAccess(),
                    onPickFolder = { picker.launch(null) },
                    onSelectSystem = selectSystemStorage,
                    onUpload = { uploadNode = it }
                )
            } else {
                RemotePane(
                    vm,
                    showHidden = showHidden,
                    onPickFolder = { picker.launch(null) },
                    recentDirs = recentDirs,
                    onOpenPath = vm::openRemotePath,
                    onCreateSession = {
                        vm.remoteVmPath?.let { vmPath ->
                            appVm.launchTerminal(
                                TerminalRequest(
                                    mode = "new",
                                    cwd = vmPath,
                                    title = "新会话",
                                    skip = appVm.skipPermissions
                                )
                            )
                            onOpenTerminal()
                        }
                    }
                )
            }
        }

        if (vm.transferring) {
            TransferCard(vm)
        }
        vm.message?.let { MessageCard(it) }
    }

    vm.pendingUpload?.let { pending ->
        AlertDialog(
            onDismissRequest = vm::clearPending,
            title = { Text("远程已存在") },
            text = { Text("覆盖远程文件「${pending.node.name}」？") },
            confirmButton = {
                TextButton(onClick = vm::confirmUploadOverwrite) { Text("覆盖") }
            },
            dismissButton = {
                TextButton(onClick = vm::clearPending) { Text("取消") }
            }
        )
    }
    vm.pendingDownload?.let { entry ->
        AlertDialog(
            onDismissRequest = vm::clearPending,
            title = { Text("本机已存在") },
            text = { Text("覆盖本机文件「${entry.name}」？") },
            confirmButton = {
                TextButton(onClick = vm::confirmDownloadOverwrite) { Text("覆盖") }
            },
            dismissButton = {
                TextButton(onClick = vm::clearPending) { Text("取消") }
            }
        )
    }

    uploadNode?.let { node ->
        val defaultProjectPath = if (vm.remotePath == "/Users/YOUR_USER") {
            recentDirs.firstOrNull { it.first != "/Users/YOUR_USER" }?.first ?: "/Users/YOUR_USER"
        } else {
            vm.remotePath
        }
        RemoteFolderPickerDialog(
            appVm = appVm,
            initialProjectPath = defaultProjectPath,
            recentProjects = recentDirs.map { it.first },
            fileName = node.name,
            onDismiss = { uploadNode = null },
            onConfirm = { targetDir ->
                uploadNode = null
                vm.uploadLocal(node, targetDir = targetDir)
            }
        )
    }
}

@Composable
private fun FilesSwitch(selected: Int, onSelect: (Int) -> Unit) {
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
        FilesPill("本机", selected == TAB_LOCAL, Modifier.weight(1f)) { onSelect(TAB_LOCAL) }
        FilesPill("远程 Mac", selected == TAB_REMOTE, Modifier.weight(1f)) { onSelect(TAB_REMOTE) }
    }
}

@Composable
private fun FilesPill(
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
private fun LocalPane(
    vm: FilesViewModel,
    showHidden: Boolean,
    hasSystemAccess: Boolean,
    onPickFolder: () -> Unit,
    onSelectSystem: () -> Unit,
    onUpload: (LocalNode) -> Unit
) {
    var menuOpen by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = vm::goLocalUp, enabled = vm.localStack.size > 1) {
                Icon(Icons.Outlined.KeyboardArrowUp, contentDescription = "上一级")
            }
            Column(Modifier.weight(1f)) {
                Text(
                    vm.localBreadcrumb.ifBlank { "本机文件" },
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    when (vm.localSource) {
                        is LocalSource.App -> "App 专属目录 · 可切换手机存储或系统文件夹"
                        is LocalSource.System -> "手机存储 · 已授予所有文件访问权限"
                        is LocalSource.Tree -> "系统授权文件夹"
                    },
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Box {
                TextButton(onClick = { menuOpen = true }) {
                    Text("目录", fontSize = 10.sp)
                }
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false }
                ) {
                    DropdownMenuItem(
                        text = { Text("App 文件") },
                        onClick = {
                            menuOpen = false
                            vm.useAppFolder()
                        }
                    )
                    DropdownMenuItem(
                        text = {
                            Text(if (hasSystemAccess) "手机存储" else "手机存储（需授权）")
                        },
                        onClick = {
                            menuOpen = false
                            onSelectSystem()
                        }
                    )
                    DropdownMenuItem(
                        text = { Text("选择系统文件夹") },
                        onClick = {
                            menuOpen = false
                            onPickFolder()
                        }
                    )
                }
            }
        }
        Text(
            "点文件右侧 ↑ 选择上传目录（默认 ${prettyRemote(vm.remotePath)}）",
            fontSize = 9.sp,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 2.dp)
        )

        if (vm.localSource is LocalSource.System && vm.localStack.size == 1) {
            val entriesByName = vm.localEntries.associateBy { it.name }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                listOf("Download", "Documents", "DCIM", "Pictures").forEach { name ->
                    entriesByName[name]?.let { entry ->
                        Surface(
                            color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f),
                            shape = RoundedCornerShape(16.dp),
                            modifier = Modifier.clickable { vm.openLocal(entry) }
                        ) {
                            Text(
                                name,
                                fontSize = 10.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                            )
                        }
                    }
                }
            }
        }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
        ) {
            val entries = vm.localEntries.filter { showHidden || !it.name.startsWith(".") }
            when {
                vm.localLoading -> LoadingRow("读取本机目录…")
                vm.localError != null -> ErrorRow(vm.localError.orEmpty()) { vm.loadLocal() }
                entries.isEmpty() -> EmptyRow(
                    if (vm.localEntries.isEmpty()) "这个文件夹是空的"
                    else "只有隐藏文件，点右上角眼睛显示"
                )
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    if (vm.localStack.size > 1) {
                        item(key = "parent") {
                            ParentRow("上一级") { vm.goLocalUp() }
                        }
                    }
                    items(entries, key = { it.key.ifBlank { it.name } }) { node ->
                        LocalRow(vm, node, onUpload)
                    }
                }
            }
        }

        if (vm.localSource !is LocalSource.App) {
            TextButton(
                onClick = vm::useAppFolder,
                modifier = Modifier.padding(horizontal = 12.dp)
            ) {
                Text("恢复 App 默认目录", fontSize = 10.sp)
            }
        }
    }
}

@Composable
private fun ParentRow(label: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            Icons.Outlined.KeyboardArrowUp,
            contentDescription = null,
            modifier = Modifier.size(20.dp),
            tint = MaterialTheme.colorScheme.primary
        )
        Spacer(Modifier.width(8.dp))
        Text(label, fontSize = 12.sp, color = MaterialTheme.colorScheme.primary)
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.35f))
}

@Composable
private fun LocalRow(
    vm: FilesViewModel,
    node: LocalNode,
    onUpload: (LocalNode) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = node.isDir) { vm.openLocal(node) }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            fileIcon(node.name, node.isDir),
            contentDescription = null,
            modifier = Modifier.size(22.dp),
            tint = if (node.isDir) MaterialTheme.colorScheme.primary
            else MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                node.name,
                fontSize = 13.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                if (node.isDir) "文件夹"
                else "${formatSize(node.size)} · ${formatDate(node.modified)}",
                fontSize = 9.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (node.isDir) {
            Icon(
                Icons.Outlined.ChevronRight,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.outline,
                modifier = Modifier.size(18.dp)
            )
        } else {
            IconButton(
                onClick = { onUpload(node) },
                enabled = !vm.transferring
            ) {
                Icon(
                    Icons.Outlined.Upload,
                    contentDescription = "上传",
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.35f))
}

@Composable
private fun RemotePane(
    vm: FilesViewModel,
    showHidden: Boolean,
    onPickFolder: () -> Unit,
    recentDirs: List<Pair<String, String>>,
    onOpenPath: (String) -> Unit,
    onCreateSession: () -> Unit
) {
    val clipboard = LocalClipboardManager.current
    Column(Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = vm::goRemoteUp, enabled = vm.remoteParent != null) {
                Icon(Icons.Outlined.KeyboardArrowUp, contentDescription = "上一级")
            }
            Column(Modifier.weight(1f)) {
                Text(
                    prettyRemote(vm.remotePath),
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    "远程 Mac · 下载到：${vm.currentLocalDir?.name ?: "未选择"}",
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            TextButton(
                onClick = onCreateSession,
                enabled = vm.remoteVmPath != null
            ) {
                Text("新会话", fontSize = 10.sp)
            }
            IconButton(onClick = vm::refreshRemote) {
                Icon(Icons.Outlined.Refresh, contentDescription = "刷新")
            }
        }

        vm.remoteVmPath?.let { path ->
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "VM: $path",
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                IconButton(
                    onClick = {
                        clipboard.setText(AnnotatedString(path))
                        vm.notify("已复制 VM 路径")
                    },
                    modifier = Modifier.size(28.dp)
                ) {
                    Icon(
                        Icons.Outlined.ContentCopy,
                        contentDescription = "复制 VM 路径",
                        modifier = Modifier.size(14.dp)
                    )
                }
            }
        }

        if (recentDirs.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "会话目录",
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                recentDirs.forEach { (path, label) ->
                    val isCurrent = vm.remotePath == path
                    Surface(
                        color = if (isCurrent) {
                            MaterialTheme.colorScheme.primary.copy(alpha = 0.22f)
                        } else {
                            MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f)
                        },
                        shape = RoundedCornerShape(16.dp),
                        modifier = Modifier.clickable { onOpenPath(path) }
                    ) {
                        Text(
                            label,
                            fontSize = 10.sp,
                            color = if (isCurrent) MaterialTheme.colorScheme.primary
                            else MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp)
                        )
                    }
                }
            }
        }

        if (vm.currentLocalDir == null) {
            Row(
                modifier = Modifier.padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    "下载前需要选择本机文件夹",
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.weight(1f)
                )
                TextButton(onClick = onPickFolder) { Text("选择", fontSize = 10.sp) }
            }
        }

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
        ) {
            val entries = vm.remoteEntries.filter { showHidden || !it.name.startsWith(".") }
            when {
                vm.remoteLoading -> LoadingRow("读取远程目录…")
                vm.remoteError != null -> ErrorRow(vm.remoteError.orEmpty()) { vm.refreshRemote() }
                entries.isEmpty() -> EmptyRow(
                    if (vm.remoteEntries.isEmpty()) "这个远程文件夹是空的"
                    else "只有隐藏文件，点右上角眼睛显示"
                )
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    if (vm.remoteParent != null) {
                        item(key = "parent") {
                            ParentRow("上一级") { vm.goRemoteUp() }
                        }
                    }
                    items(entries, key = { it.path }) { entry ->
                        RemoteRow(vm, entry)
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteRow(vm: FilesViewModel, entry: RemoteFileEntry) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = entry.isDir) { vm.openRemote(entry) }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            fileIcon(entry.name, entry.isDir),
            contentDescription = null,
            modifier = Modifier.size(22.dp),
            tint = if (entry.isDir) MaterialTheme.colorScheme.primary
            else MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                entry.name,
                fontSize = 13.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                if (entry.isDir) "文件夹"
                else "${formatSize(entry.size)} · ${formatDate((entry.mtime * 1000).toLong())}",
                fontSize = 9.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (entry.isDir) {
            Icon(
                Icons.Outlined.ChevronRight,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.outline,
                modifier = Modifier.size(18.dp)
            )
        } else {
            IconButton(
                onClick = { vm.downloadRemote(entry) },
                enabled = !vm.transferring && vm.currentLocalDir != null
            ) {
                Icon(
                    Icons.Outlined.Download,
                    contentDescription = "下载",
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.35f))
}

@Composable
private fun TransferCard(vm: FilesViewModel) {
    Surface(
        color = MaterialTheme.colorScheme.surface,
        tonalElevation = 2.dp
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    vm.transferLabel,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                vm.transferProgress?.let {
                    Text(
                        "${(it * 100).toInt()}%",
                        fontSize = 10.sp,
                        color = MaterialTheme.colorScheme.primary
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
            val progress = vm.transferProgress
            if (progress == null) {
                LinearProgressIndicator(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(3.dp)
                )
            } else {
                LinearProgressIndicator(
                    progress = { progress },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(3.dp)
                )
            }
        }
    }
}

@Composable
private fun MessageCard(text: String) {
    Surface(color = MaterialTheme.colorScheme.primaryContainer) {
        Text(
            text,
            fontSize = 10.sp,
            color = MaterialTheme.colorScheme.onPrimaryContainer,
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp)
        )
    }
}

@Composable
private fun LoadingRow(text: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
            Spacer(Modifier.height(8.dp))
            Text(text, fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ErrorRow(text: String, onRetry: () -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            modifier = Modifier.padding(24.dp)
        ) {
            Text(text, fontSize = 11.sp, color = MaterialTheme.colorScheme.error)
            TextButton(onClick = onRetry) { Text("重试") }
        }
    }
}

@Composable
private fun EmptyRow(text: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text(text, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun fileIcon(name: String, isDir: Boolean): ImageVector {
    if (isDir) return Icons.Outlined.Folder
    val extension = name.substringAfterLast('.', "").lowercase()
    return when {
        extension in setOf("png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "svg") ->
            Icons.Outlined.Image
        extension in setOf(
            "kt", "kts", "java", "py", "js", "ts", "tsx", "jsx", "swift", "c", "cpp",
            "h", "go", "rs", "sh", "json", "yaml", "yml", "toml", "xml", "html",
            "css", "sql"
        ) -> Icons.Outlined.Code
        extension in setOf("zip", "rar", "7z", "gz", "tgz", "tar", "bz2", "xz") ->
            Icons.Outlined.Archive
        extension in setOf(
            "md", "txt", "log", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv"
        ) -> Icons.Outlined.Description
        else -> Icons.Outlined.InsertDriveFile
    }
}

private fun formatSize(bytes: Long): String {
    if (bytes <= 0) return "0 B"
    val units = arrayOf("B", "KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var index = 0
    while (value >= 1024 && index < units.lastIndex) {
        value /= 1024
        index++
    }
    return if (index == 0) "$bytes B"
    else String.format(Locale.US, "%.1f %s", value, units[index])
}

private fun formatDate(millis: Long): String {
    if (millis <= 0) return ""
    return SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(millis))
}

private fun prettyRemote(path: String): String {
    val home = "/Users/YOUR_USER"
    return when {
        path == home -> "~"
        path.startsWith("$home/") -> "~/" + path.removePrefix("$home/")
        else -> path
    }
}

private fun sessionDirs(sessions: List<SessionSummary>): List<Pair<String, String>> {
    val prefix = "/Volumes/My Shared Files/Home"
    return sessions.mapNotNull { session ->
        val vmPath = session.cwd ?: return@mapNotNull null
        val host = when {
            vmPath == prefix -> "/Users/YOUR_USER"
            vmPath.startsWith("$prefix/") -> "/Users/YOUR_USER" + vmPath.removePrefix(prefix)
            else -> return@mapNotNull null
        }
        val label = if (host == "/Users/YOUR_USER") "~" else host.substringAfterLast('/')
        host to label
    }.distinctBy { it.first }.take(4)
}
