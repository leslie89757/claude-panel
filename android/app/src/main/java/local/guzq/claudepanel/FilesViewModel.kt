package local.guzq.claudepanel

import android.Manifest
import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.webkit.MimeTypeMap
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import androidx.documentfile.provider.DocumentFile
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody
import okio.BufferedSink
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream

sealed interface LocalSource {
    data object App : LocalSource
    data object System : LocalSource
    data class Tree(val uri: Uri) : LocalSource
}

data class LocalNode(
    val name: String,
    val isDir: Boolean,
    val size: Long,
    val modified: Long,
    val file: File? = null,
    val document: DocumentFile? = null
) {
    val key: String
        get() = file?.absolutePath ?: document?.uri?.toString().orEmpty()
}

data class PendingUpload(val node: LocalNode, val targetDir: String)

private class LocalConflictException : IOException("local file exists")

class FilesViewModel(application: Application) : AndroidViewModel(application) {
    private val settings = BridgeSettings(application)
    private val api = BridgeApi(application)
    private val resolver = application.contentResolver
    private val main = Handler(Looper.getMainLooper())
    private val appRoot: File =
        (application.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: application.filesDir)
            .apply { mkdirs() }

    var baseUrl by mutableStateOf(settings.baseUrl)
        private set
    var token by mutableStateOf(settings.token)
        private set

    var remotePath by mutableStateOf("/Users/YOUR_USER")
        private set
    var remoteParent by mutableStateOf<String?>(null)
        private set
    var remoteVmPath by mutableStateOf<String?>(null)
        private set
    var remoteEntries by mutableStateOf<List<RemoteFileEntry>>(emptyList())
        private set
    var remoteLoading by mutableStateOf(false)
        private set
    var remoteError by mutableStateOf<String?>(null)
        private set

    var localSource by mutableStateOf<LocalSource>(LocalSource.App)
        private set
    var localStack by mutableStateOf<List<LocalNode>>(emptyList())
        private set
    var localEntries by mutableStateOf<List<LocalNode>>(emptyList())
        private set
    var localLoading by mutableStateOf(false)
        private set
    var localError by mutableStateOf<String?>(null)
        private set

    var transferring by mutableStateOf(false)
        private set
    var transferLabel by mutableStateOf("")
        private set
    var transferProgress by mutableStateOf<Float?>(null)
        private set
    var message by mutableStateOf<String?>(null)
        private set
    var pendingUpload by mutableStateOf<PendingUpload?>(null)
        private set
    var pendingDownload by mutableStateOf<RemoteFileEntry?>(null)
        private set

    val currentLocalDir: LocalNode?
        get() = localStack.lastOrNull()

    val localBreadcrumb: String
        get() = localStack.joinToString(" / ") { it.name }

    init {
        restoreLocalRoot()
        loadLocal()
        refreshRemote()
    }

    fun updateConnection(url: String, value: String) {
        if (url == baseUrl && value == token) return
        baseUrl = url
        token = value
        refreshRemote()
    }

    private fun restoreLocalRoot() {
        if (settings.localSource == "system" && hasSystemAccess()) {
            localSource = LocalSource.System
            localStack = listOf(systemRootNode())
            return
        }
        val saved = settings.localTreeUri
        if (settings.localSource == "tree" && saved.isNotBlank()) {
            try {
                val uri = Uri.parse(saved)
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                resolver.takePersistableUriPermission(uri, flags)
                val doc = DocumentFile.fromTreeUri(getApplication(), uri)
                if (doc != null) {
                    localSource = LocalSource.Tree(uri)
                    localStack = listOf(
                        LocalNode(
                            name = doc.name ?: "已选文件夹",
                            isDir = true,
                            size = 0,
                            modified = doc.lastModified(),
                            document = doc
                        )
                    )
                    return
                }
            } catch (_: Exception) {
            }
        }
        localSource = LocalSource.App
        localStack = listOf(appRootNode())
    }

    private fun appRootNode() = LocalNode(
        name = "App 文件",
        isDir = true,
        size = 0,
        modified = appRoot.lastModified(),
        file = appRoot
    )

    fun hasSystemAccess(): Boolean {
        val context = getApplication<Application>()
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun useSystemStorage(): Boolean {
        if (!hasSystemAccess()) return false
        settings.localSource = "system"
        localSource = LocalSource.System
        localStack = listOf(systemRootNode())
        loadLocal()
        return true
    }

    private fun systemRootNode(): LocalNode {
        val root = Environment.getExternalStorageDirectory()
        return LocalNode(
            name = "手机存储",
            isDir = true,
            size = 0,
            modified = root.lastModified(),
            file = root
        )
    }

    fun setLocalTree(uri: Uri) {
        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            resolver.takePersistableUriPermission(uri, flags)
        } catch (_: SecurityException) {
        }
        val doc = DocumentFile.fromTreeUri(getApplication(), uri)
        if (doc == null) {
            notify("无法打开这个文件夹")
            return
        }
        settings.localSource = "tree"
        settings.localTreeUri = uri.toString()
        localSource = LocalSource.Tree(uri)
        localStack = listOf(
            LocalNode(
                name = doc.name ?: "已选文件夹",
                isDir = true,
                size = 0,
                modified = doc.lastModified(),
                document = doc
            )
        )
        loadLocal()
    }

    fun useAppFolder() {
        settings.localSource = "app"
        localSource = LocalSource.App
        localStack = listOf(appRootNode())
        loadLocal()
    }

    fun loadLocal() {
        val dir = localStack.lastOrNull() ?: return
        localLoading = true
        localError = null
        viewModelScope.launch {
            try {
                localEntries = withContext(Dispatchers.IO) { listLocal(dir) }
            } catch (exception: Exception) {
                localError = exception.message ?: "读取失败"
            } finally {
                localLoading = false
            }
        }
    }

    private fun listLocal(dir: LocalNode): List<LocalNode> {
        val items: List<LocalNode> = when {
            dir.file != null -> (dir.file.listFiles() ?: emptyArray()).map { file ->
                LocalNode(
                    name = file.name,
                    isDir = file.isDirectory,
                    size = if (file.isDirectory) 0 else file.length(),
                    modified = file.lastModified(),
                    file = file
                )
            }
            dir.document != null -> dir.document.listFiles().map { doc ->
                LocalNode(
                    name = doc.name ?: "(未命名)",
                    isDir = doc.isDirectory,
                    size = if (doc.isDirectory) 0 else doc.length(),
                    modified = doc.lastModified(),
                    document = doc
                )
            }
            else -> emptyList()
        }
        return items
            .sortedWith(compareBy({ !it.isDir }, { it.name.lowercase() }))
            .take(2000)
    }

    fun openLocal(node: LocalNode) {
        if (!node.isDir) return
        localStack = localStack + node
        loadLocal()
    }

    fun goLocalUp() {
        if (localStack.size <= 1) return
        localStack = localStack.dropLast(1)
        loadLocal()
    }

    fun refreshRemote() {
        if (token.isBlank()) {
            remoteError = "请先在设置中填写 Bridge Token"
            return
        }
        remoteLoading = true
        remoteError = null
        viewModelScope.launch {
            try {
                val data = api.files(baseUrl, token, remotePath)
                remotePath = data.path
                remoteParent = data.parent
                remoteVmPath = data.vmPath
                remoteEntries = data.entries
            } catch (exception: Exception) {
                remoteError = exception.message ?: "加载远程目录失败"
            } finally {
                remoteLoading = false
            }
        }
    }

    fun openRemote(entry: RemoteFileEntry) {
        if (!entry.isDir) return
        remotePath = entry.path
        refreshRemote()
    }

    fun goRemoteUp() {
        val parent = remoteParent ?: return
        remotePath = parent
        refreshRemote()
    }

    fun openRemotePath(path: String) {
        remotePath = path
        refreshRemote()
    }

    fun uploadLocal(
        node: LocalNode,
        overwrite: Boolean = false,
        targetDir: String = remotePath
    ) {
        if (node.isDir || transferring) return
        if (token.isBlank()) {
            notify("请先在设置中填写 Bridge Token")
            return
        }
        pendingUpload = null
        transferring = true
        transferLabel = "上传 ${node.name}"
        transferProgress = 0f
        val length = when {
            node.file != null -> node.file.length()
            node.document != null -> node.document.length()
            else -> -1L
        }
        val body = object : RequestBody() {
            override fun contentType() = "application/octet-stream".toMediaTypeOrNull()
            override fun contentLength(): Long = if (length > 0) length else -1L

            override fun writeTo(sink: BufferedSink) {
                val input: InputStream = when {
                    node.file != null -> FileInputStream(node.file)
                    node.document != null -> resolver.openInputStream(node.document.uri)
                        ?: throw IOException("无法读取本地文件")
                    else -> throw IOException("无法读取本地文件")
                }
                input.use { stream ->
                    val buffer = ByteArray(64 * 1024)
                    var sent = 0L
                    var last = 0L
                    while (true) {
                        val read = stream.read(buffer)
                        if (read < 0) break
                        sink.write(buffer, 0, read)
                        sent += read
                        val now = System.currentTimeMillis()
                        if (now - last > 120) {
                            last = now
                            publishProgress(sent, length)
                        }
                    }
                }
            }
        }
        viewModelScope.launch {
            try {
                val result = api.upload(
                    baseUrl,
                    token,
                    targetDir,
                    node.name,
                    overwrite,
                    body
                )
                finishTransfer("已上传 ${result.name}")
                refreshRemote()
            } catch (exception: BridgeHttpException) {
                if (exception.code == 409) {
                    finishTransfer(null)
                    pendingUpload = PendingUpload(node, targetDir)
                } else {
                    finishTransfer("上传失败：${exception.message}")
                }
            } catch (exception: Exception) {
                finishTransfer("上传失败：${exception.message ?: "未知错误"}")
            }
        }
    }

    fun downloadRemote(entry: RemoteFileEntry, overwrite: Boolean = false) {
        if (entry.isDir || transferring) return
        val dir = currentLocalDir ?: run {
            notify("请先选择一个本机文件夹")
            return
        }
        pendingDownload = null
        transferring = true
        transferLabel = "下载 ${entry.name}"
        transferProgress = 0f
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { writeRemoteToLocal(dir, entry, overwrite) }
                finishTransfer("已下载 ${entry.name}")
                loadLocal()
            } catch (exception: LocalConflictException) {
                finishTransfer(null)
                pendingDownload = entry
            } catch (exception: BridgeHttpException) {
                finishTransfer("下载失败：${exception.message}")
            } catch (exception: Exception) {
                finishTransfer("下载失败：${exception.message ?: "未知错误"}")
            }
        }
    }

    private suspend fun writeRemoteToLocal(
        dir: LocalNode,
        entry: RemoteFileEntry,
        overwrite: Boolean
    ) {
        if (dir.file != null) {
            val target = File(dir.file, entry.name)
            if (target.exists() && target.isDirectory) throw IOException("同名目录已存在")
            if (target.exists() && !overwrite) throw LocalConflictException()
            val temp = File(dir.file, ".${entry.name}.part-${System.nanoTime()}")
            try {
                FileOutputStream(temp).use { sink ->
                    api.download(baseUrl, token, entry.path, sink) { done, total ->
                        publishProgress(done, total)
                    }
                }
                if (target.exists()) target.delete()
                if (!temp.renameTo(target)) throw IOException("无法保存文件")
            } finally {
                temp.delete()
            }
            return
        }
        val docDir = dir.document ?: throw IOException("本地目录不可用")
        val existing = docDir.findFile(entry.name)
        if (existing != null && existing.isDirectory) throw IOException("同名目录已存在")
        if (existing != null && !overwrite) throw LocalConflictException()
        val outDoc = existing ?: docDir.createFile(mimeType(entry.name), entry.name)
            ?: throw IOException("无法创建本地文件")
        resolver.openOutputStream(outDoc.uri, "wt")?.use { sink ->
            api.download(baseUrl, token, entry.path, sink) { done, total ->
                publishProgress(done, total)
            }
        } ?: throw IOException("无法写入本地文件")
    }

    fun confirmUploadOverwrite() {
        val pending = pendingUpload ?: return
        pendingUpload = null
        uploadLocal(pending.node, overwrite = true, targetDir = pending.targetDir)
    }

    fun confirmDownloadOverwrite() {
        val entry = pendingDownload ?: return
        pendingDownload = null
        downloadRemote(entry, overwrite = true)
    }

    fun clearPending() {
        pendingUpload = null
        pendingDownload = null
    }

    fun notify(text: String) {
        message = text
        main.postDelayed({
            if (message == text) message = null
        }, 4000)
    }

    private fun finishTransfer(text: String?) {
        transferring = false
        transferProgress = null
        if (text != null) notify(text)
    }

    private fun publishProgress(done: Long, total: Long?) {
        if (total == null || total <= 0) return
        val value = (done.toDouble() / total.toDouble()).toFloat().coerceIn(0f, 1f)
        main.post { transferProgress = value }
    }

    private fun mimeType(name: String): String {
        val extension = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"
    }
}
