package local.guzq.claudepanel

import android.app.Application
import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody
import okio.BufferedSink
import java.io.IOException

data class TerminalRequest(
    val mode: String,
    val cwd: String,
    val resumeId: String? = null,
    val file: String? = null,
    val nodeUuid: String? = null,
    val title: String? = null,
    val skip: Boolean = true,
    val force: Boolean = false
)

data class SessionTarget(
    val sessionId: String,
    val file: String,
    val cwd: String,
    val title: String,
    val skip: Boolean = true
)

class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val settings = BridgeSettings(application)
    private val api = BridgeApi(application)

    var baseUrl by mutableStateOf(settings.baseUrl)
    var token by mutableStateOf(settings.token)
    var defaultCwd by mutableStateOf(settings.lastCwd)
    var skipPermissions by mutableStateOf(settings.skipPermissions)

    var projects by mutableStateOf<List<ProjectInfo>>(emptyList())
    var sessions by mutableStateOf<List<SessionSummary>>(emptyList())
    var selectedProject by mutableStateOf<String?>(null)
    var loading by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    var healthy by mutableStateOf<Boolean?>(null)
    var terminalRequest by mutableStateOf<TerminalRequest?>(null)
    var sessionTarget by mutableStateOf<SessionTarget?>(null)
    var timeline by mutableStateOf<TimelineResponse?>(null)
    var timelineLoading by mutableStateOf(false)
    var timelineError by mutableStateOf<String?>(null)
    var timelineRevision by mutableStateOf(0)

    init {
        refresh()
    }

    fun refresh() {
        if (token.isBlank()) {
            healthy = false
            error = "请先在设置中填写 Bridge Token"
            return
        }
        viewModelScope.launch {
            loading = true
            error = null
            healthy = runCatching { api.health(baseUrl) }.getOrDefault(false)
            try {
                projects = api.projects(baseUrl, token).projects
                sessions = api.sessions(baseUrl, token, selectedProject).sessions
                healthy = true
            } catch (exception: Exception) {
                error = exception.message ?: "连接失败"
                healthy = false
            } finally {
                loading = false
            }
        }
    }

    fun selectProject(path: String?) {
        selectedProject = path
        if (token.isBlank()) return
        viewModelScope.launch {
            loading = true
            error = null
            try {
                sessions = api.sessions(baseUrl, token, path).sessions
                healthy = true
            } catch (exception: Exception) {
                error = exception.message ?: "加载会话失败"
                healthy = false
            } finally {
                loading = false
            }
        }
    }

    fun rememberLaunch(cwd: String, skip: Boolean) {
        defaultCwd = cwd.trim().ifEmpty { "/Users/YOUR_USER" }
        skipPermissions = skip
        settings.lastCwd = defaultCwd
        settings.skipPermissions = skip
    }

    fun saveSettings(url: String, newToken: String, cwd: String, skip: Boolean) {
        baseUrl = url.trim().trimEnd('/')
        token = newToken.trim()
        defaultCwd = cwd.trim().ifEmpty { "/Users/YOUR_USER" }
        skipPermissions = skip
        settings.baseUrl = baseUrl
        settings.token = token
        settings.lastCwd = defaultCwd
        settings.skipPermissions = skip
        selectedProject = null
        refresh()
    }

    fun launchTerminal(request: TerminalRequest) {
        terminalRequest = request.copy(cwd = sanitizeCwd(request.cwd))
    }

    fun openSession(session: SessionSummary) {
        val target = SessionTarget(
            sessionId = session.id,
            file = session.file,
            cwd = sanitizeCwd(session.cwd),
            title = session.titleForDisplay(),
            skip = skipPermissions
        )
        sessionTarget = target
        timeline = null
        timelineError = null
        fetchTimeline(target.file)
    }

    fun refreshTimeline() {
        sessionTarget?.file?.let(::fetchTimeline)
    }

    fun refreshTimelineQuietly() {
        val target = sessionTarget ?: return
        if (token.isBlank()) return
        viewModelScope.launch {
            try {
                val data = api.timeline(baseUrl, token, target.file)
                if (sessionTarget?.file == target.file) {
                    timeline = data
                }
            } catch (_: Exception) {
            }
        }
    }

    fun closeSession() {
        sessionTarget = null
        timeline = null
        timelineError = null
    }

    fun terminalRequestFor(target: SessionTarget, force: Boolean = false): TerminalRequest =
        TerminalRequest(
            mode = "resume",
            cwd = target.cwd,
            resumeId = target.sessionId,
            title = target.title,
            skip = target.skip,
            force = force
        )

    private fun fetchTimeline(file: String) {
        if (token.isBlank()) {
            timelineError = "请先在设置中填写 Bridge Token"
            return
        }
        viewModelScope.launch {
            timelineLoading = true
            timelineError = null
            try {
                val data = api.timeline(baseUrl, token, file)
                if (sessionTarget?.file == file) {
                    timeline = data
                }
            } catch (exception: Exception) {
                timelineError = exception.message ?: "加载会话失败"
            } finally {
                timelineLoading = false
                timelineRevision += 1
            }
        }
    }

    private fun sanitizeCwd(cwd: String?): String {
        val candidate = cwd?.trim().orEmpty()
        val allowed = candidate == "/Users/YOUR_USER" ||
            candidate.startsWith("/Users/YOUR_USER/") ||
            candidate == "/Volumes/My Shared Files" ||
            candidate.startsWith("/Volumes/My Shared Files/")
        return if (allowed) candidate else defaultCwd
    }

    fun terminalWsUrl(request: TerminalRequest): String = api.terminalWsUrl(
        baseUrl = baseUrl,
        mode = request.mode,
        cwd = request.cwd,
        resumeId = request.resumeId,
        file = request.file,
        nodeUuid = request.nodeUuid,
        skip = request.skip,
        force = request.force
    )

    suspend fun listRemoteFiles(path: String): FilesResponse =
        api.files(baseUrl, token, path)

    fun attachmentDisplayName(uri: Uri): String {
        val resolver = getApplication<Application>().contentResolver
        return (queryDisplayName(resolver, uri) ?: "attachment")
            .substringAfterLast('/')
            .substringAfterLast('\\')
            .ifBlank { "attachment" }
    }

    fun hostProjectDir(cwdVm: String): String? {
        val prefix = "/Volumes/My Shared Files/Home"
        return when {
            cwdVm == prefix -> "/Users/YOUR_USER"
            cwdVm.startsWith("$prefix/") -> "/Users/YOUR_USER" + cwdVm.removePrefix(prefix)
            else -> null
        }
    }

    fun recentProjectDirs(): List<String> = sessions
        .mapNotNull { session -> session.cwd?.let(::hostProjectDir) }
        .distinct()
        .take(6)

    suspend fun uploadAttachment(
        uri: Uri,
        hostDir: String,
        fallbackName: String
    ): UploadResponse {
        val resolver = getApplication<Application>().contentResolver
        val (name, size) = withContext(Dispatchers.IO) {
            val display = queryDisplayName(resolver, uri) ?: fallbackName
            val cleaned = display
                .substringAfterLast('/')
                .substringAfterLast('\\')
                .ifBlank { "attachment" }
            cleaned to queryDisplaySize(resolver, uri)
        }
        val mime = resolver.getType(uri) ?: "application/octet-stream"
        val makeBody = {
            object : RequestBody() {
                override fun contentType() = mime.toMediaTypeOrNull()
                override fun contentLength(): Long = if (size > 0) size else -1L
                override fun writeTo(sink: BufferedSink) {
                    resolver.openInputStream(uri)?.use { input ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            sink.write(buffer, 0, read)
                        }
                    } ?: throw IOException("无法读取所选文件")
                }
            }
        }
        var attempt = 0
        while (true) {
            val candidate = if (attempt == 0) name else addSuffix(name, attempt)
            try {
                return api.upload(
                    baseUrl = baseUrl,
                    token = token,
                    dir = hostDir,
                    name = candidate,
                    overwrite = false,
                    body = makeBody()
                )
            } catch (exception: BridgeHttpException) {
                if (exception.code == 409 && attempt < 20) {
                    attempt += 1
                    continue
                }
                throw exception
            }
        }
    }

    private fun addSuffix(name: String, index: Int): String {
        val dot = name.lastIndexOf('.')
        return if (dot > 0) {
            name.substring(0, dot) + "-" + index + name.substring(dot)
        } else {
            "$name-$index"
        }
    }

    private fun queryDisplayName(resolver: ContentResolver, uri: Uri): String? {
        return try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                }
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplaySize(resolver: ContentResolver, uri: Uri): Long {
        return try {
            resolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else -1L
                } ?: -1L
        } catch (_: Exception) {
            -1L
        }
    }
}
