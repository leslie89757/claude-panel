package local.guzq.claudepanel

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class ActiveSessionInfo(
    @SerialName("session_id") val sessionId: String = "",
    val pid: Int? = null,
    val cwd: String? = null,
    val status: String? = null,
    val name: String? = null,
    val entrypoint: String? = null
)

@Serializable
data class ProjectInfo(
    val path: String,
    val name: String,
    @SerialName("session_count") val sessionCount: Int = 0,
    @SerialName("last_activity") val lastActivity: Double = 0.0,
    @SerialName("host_path") val hostPath: String? = null
)

@Serializable
data class ProjectsResponse(
    val projects: List<ProjectInfo> = emptyList(),
    val active: List<ActiveSessionInfo> = emptyList()
)

@Serializable
data class SessionSummary(
    val id: String,
    val file: String,
    val cwd: String? = null,
    val title: String = "",
    val updated: Double = 0.0,
    val size: Int = 0,
    val messages: Int = 0,
    @SerialName("user_messages") val userMessages: Int = 0,
    @SerialName("assistant_messages") val assistantMessages: Int = 0,
    @SerialName("tool_calls") val toolCalls: Int = 0,
    val model: String = "",
    val branch: String = "",
    val entrypoint: String = "",
    val active: Boolean? = null,
    @SerialName("active_status") val activeStatus: String? = null,
    @SerialName("active_name") val activeName: String? = null,
    @SerialName("active_entrypoint") val activeEntrypoint: String? = null,
    @SerialName("host_path") val hostPath: String? = null,
    @SerialName("compact_count") val compactCount: Int? = null,
    val alias: String? = null,
    @SerialName("display_title") val displayTitle: String? = null,
    @SerialName("fork_parent_id") val forkParentId: String? = null,
    @SerialName("fork_parent_title") val forkParentTitle: String? = null,
    @SerialName("fork_created_at") val forkCreatedAt: Double? = null
)

fun SessionSummary.titleForDisplay(): String =
    displayTitle?.trim()?.takeIf { it.isNotEmpty() }
        ?: alias?.trim()?.takeIf { it.isNotEmpty() }
        ?: title.ifBlank { activeName ?: "会话" }

fun entrypointLabel(value: String?): String? {
    val text = value?.trim().orEmpty()
    if (text.isEmpty()) return null
    val lower = text.lowercase()
    return when {
        lower.contains("vscode") -> "VSCode"
        lower.contains("cli") -> "CLI"
        else -> text
    }
}

@Serializable
data class SessionsResponse(val sessions: List<SessionSummary> = emptyList())

@Serializable
data class CapabilityFlags(
    @SerialName("continue") val canContinue: Boolean = false,
    val resume: Boolean = false,
    @SerialName("fork_session") val forkSession: Boolean = false,
    @SerialName("session_id") val sessionId: Boolean = false,
    @SerialName("resume_session_at") val resumeSessionAt: Boolean = false
)

@Serializable
data class Capabilities(
    val version: String = "",
    val flags: CapabilityFlags = CapabilityFlags(),
    @SerialName("sdk_available") val sdkAvailable: Boolean = false,
    @SerialName("launcher_status") val launcherStatus: String = ""
)

@Serializable
data class TimelineNode(
    val id: String,
    val uuid: String? = null,
    @SerialName("parent_uuid") val parentUuid: String? = null,
    val kind: String = "",
    val role: String = "",
    val timestamp: String? = null,
    val text: String = "",
    @SerialName("tool_name") val toolName: String = "",
    @SerialName("tool_summary") val toolSummary: String = ""
)

@Serializable
data class TimelineResponse(
    val id: String = "",
    val file: String = "",
    val cwd: String? = null,
    val title: String = "",
    val nodes: List<TimelineNode> = emptyList(),
    val truncated: Boolean? = null,
    val active: Boolean? = null,
    @SerialName("active_status") val activeStatus: String? = null,
    @SerialName("active_entrypoint") val activeEntrypoint: String? = null,
    val model: String = "",
    val branch: String = "",
    val messages: Int = 0,
    @SerialName("host_path") val hostPath: String? = null,
    val alias: String? = null,
    @SerialName("display_title") val displayTitle: String? = null
)

@Serializable
data class RemoteFileEntry(
    val name: String,
    val path: String,
    @SerialName("is_dir") val isDir: Boolean = false,
    val size: Long = 0,
    val mtime: Double = 0.0,
    @SerialName("vm_path") val vmPath: String? = null
)

@Serializable
data class FilesResponse(
    val path: String = "/Users/YOUR_USER",
    val parent: String? = null,
    @SerialName("vm_path") val vmPath: String? = null,
    val entries: List<RemoteFileEntry> = emptyList(),
    val truncated: Boolean? = null
)

@Serializable
data class UploadResponse(
    val path: String = "",
    val name: String = "",
    val size: Long = 0,
    @SerialName("vm_path") val vmPath: String? = null
)
