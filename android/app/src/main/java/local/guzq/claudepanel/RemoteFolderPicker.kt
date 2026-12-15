package local.guzq.claudepanel

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun RemoteFolderPickerDialog(
    appVm: AppViewModel,
    initialProjectPath: String,
    recentProjects: List<String>,
    fileName: String,
    onDismiss: () -> Unit,
    onConfirm: (String) -> Unit
) {
    var tab by remember { mutableStateOf(0) }
    var projectPath by remember(initialProjectPath) { mutableStateOf(initialProjectPath) }
    var systemPath by remember { mutableStateOf("/Users/YOUR_USER") }
    var parent by remember { mutableStateOf<String?>(null) }
    var dirs by remember { mutableStateOf<List<RemoteFileEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    val currentPath = if (tab == 0) projectPath else systemPath
    val setCurrentPath: (String) -> Unit = { value ->
        if (tab == 0) projectPath = value else systemPath = value
    }

    LaunchedEffect(currentPath) {
        loading = true
        error = null
        try {
            val data = appVm.listRemoteFiles(currentPath)
            parent = data.parent
            dirs = data.entries.filter { it.isDir && !it.name.startsWith(".") }
        } catch (exception: Exception) {
            error = exception.message ?: "读取目录失败"
        } finally {
            loading = false
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("上传到") },
        text = {
            Column(Modifier.fillMaxWidth()) {
                Text(
                    "文件：$fileName",
                    fontSize = 10.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(Modifier.height(6.dp))
                UploadTabs(tab) { tab = it }
                if (tab == 0 && recentProjects.isNotEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(vertical = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            "最近项目",
                            fontSize = 9.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        recentProjects.forEach { project ->
                            val isCurrent = project == projectPath
                            Surface(
                                color = if (isCurrent) {
                                    MaterialTheme.colorScheme.primary.copy(alpha = 0.22f)
                                } else {
                                    MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f)
                                },
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.clickable { projectPath = project }
                            ) {
                                Text(
                                    if (project == "/Users/YOUR_USER") "~"
                                    else project.substringAfterLast('/'),
                                    fontSize = 9.sp,
                                    color = if (isCurrent) MaterialTheme.colorScheme.primary
                                    else MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp)
                                )
                            }
                        }
                    }
                }
                Spacer(Modifier.height(2.dp))
                Text(
                    displayRemotePath(currentPath),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Medium,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(
                        onClick = { parent?.let(setCurrentPath) },
                        enabled = parent != null
                    ) { Text("上一级", fontSize = 10.sp) }
                    TextButton(
                        onClick = { setCurrentPath("/Users/YOUR_USER") },
                        enabled = currentPath != "/Users/YOUR_USER"
                    ) { Text("主目录", fontSize = 10.sp) }
                }
                HorizontalDivider(
                    color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f)
                )
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 270.dp)
                ) {
                    when {
                        loading -> CircularProgressIndicator(
                            modifier = Modifier
                                .align(Alignment.Center)
                                .size(22.dp),
                            strokeWidth = 2.dp
                        )
                        error != null -> Text(
                            error.orEmpty(),
                            color = MaterialTheme.colorScheme.error,
                            fontSize = 11.sp,
                            modifier = Modifier.padding(8.dp)
                        )
                        else -> LazyColumn(Modifier.fillMaxWidth()) {
                            if (parent != null) {
                                item(key = "parent") {
                                    FolderChoiceRow("..", "上一级目录") {
                                        parent?.let(setCurrentPath)
                                    }
                                }
                            }
                            items(dirs, key = { it.path }) { entry ->
                                FolderChoiceRow(entry.name, null) {
                                    setCurrentPath(entry.path)
                                }
                            }
                            if (dirs.isEmpty() && parent == null) {
                                item(key = "empty") {
                                    Text(
                                        "这个目录没有子文件夹",
                                        fontSize = 10.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(8.dp)
                                    )
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(currentPath) }) { Text("上传到此处") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        }
    )
}

@Composable
private fun UploadTabs(selected: Int, onSelect: (Int) -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(
                MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f),
                RoundedCornerShape(10.dp)
            )
            .padding(3.dp)
    ) {
        UploadTabPill("项目目录", selected == 0, Modifier.weight(1f)) { onSelect(0) }
        UploadTabPill("系统目录", selected == 1, Modifier.weight(1f)) { onSelect(1) }
    }
}

@Composable
private fun UploadTabPill(
    label: String,
    selected: Boolean,
    modifier: Modifier,
    onClick: () -> Unit
) {
    Box(
        modifier = modifier
            .height(30.dp)
            .background(
                if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.22f)
                else Color.Transparent,
                RoundedCornerShape(8.dp)
            )
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Text(
            label,
            fontSize = 11.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) MaterialTheme.colorScheme.primary
            else MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun FolderChoiceRow(name: String, subtitle: String?, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 4.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            Icons.Outlined.Folder,
            contentDescription = null,
            modifier = Modifier.size(18.dp),
            tint = MaterialTheme.colorScheme.primary
        )
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Text(name, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) {
                Text(
                    subtitle,
                    fontSize = 9.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

fun displayRemotePath(path: String): String {
    val home = "/Users/YOUR_USER"
    return when {
        path == home -> "~"
        path.startsWith("$home/") -> "~/" + path.removePrefix("$home/")
        else -> path
    }
}
