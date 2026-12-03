package local.guzq.claudepanel

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.Request
import okhttp3.RequestBody
import java.io.IOException
import java.io.OutputStream

class BridgeHttpException(val code: Int, message: String) : IOException(message)

class BridgeApi(context: Context) {
    private val appContext = context.applicationContext
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
    }

    private val client by lazy { BridgeHttp.client(appContext) }

    suspend fun health(baseUrl: String): Boolean = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(baseUrl.trimEnd('/') + "/api/health")
            .build()
        client.newCall(request).execute().use { it.isSuccessful }
    }

    suspend fun projects(baseUrl: String, token: String): ProjectsResponse {
        val body = get(baseUrl.trimEnd('/') + "/api/projects", token)
        return json.decodeFromString(ProjectsResponse.serializer(), body)
    }

    suspend fun sessions(
        baseUrl: String,
        token: String,
        project: String?
    ): SessionsResponse {
        val builder = Uri.parse(baseUrl.trimEnd('/')).buildUpon().path("/api/sessions")
        if (!project.isNullOrBlank()) {
            builder.appendQueryParameter("project", project)
        }
        val body = get(builder.build().toString(), token)
        return json.decodeFromString(SessionsResponse.serializer(), body)
    }

    suspend fun capabilities(baseUrl: String, token: String): Capabilities {
        val body = get(baseUrl.trimEnd('/') + "/api/capabilities", token)
        return json.decodeFromString(Capabilities.serializer(), body)
    }

    suspend fun timeline(baseUrl: String, token: String, file: String): TimelineResponse {
        val url = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
            .path("/api/timeline")
            .appendQueryParameter("file", file)
            .build()
            .toString()
        val body = get(url, token)
        return json.decodeFromString(TimelineResponse.serializer(), body)
    }

    suspend fun files(baseUrl: String, token: String, path: String): FilesResponse {
        val url = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
            .path("/api/files")
            .appendQueryParameter("path", path)
            .build()
            .toString()
        return json.decodeFromString(FilesResponse.serializer(), get(url, token))
    }

    suspend fun upload(
        baseUrl: String,
        token: String,
        dir: String,
        name: String,
        overwrite: Boolean,
        body: RequestBody
    ): UploadResponse = withContext(Dispatchers.IO) {
        val url = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
            .path("/api/files/upload")
            .appendQueryParameter("dir", dir)
            .appendQueryParameter("name", name)
            .appendQueryParameter("overwrite", overwrite.toString())
            .build()
            .toString()
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $token")
            .post(body)
            .build()
        client.newCall(request).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                throw BridgeHttpException(response.code, errorMessage(text, response.code))
            }
            json.decodeFromString(UploadResponse.serializer(), text)
        }
    }

    suspend fun download(
        baseUrl: String,
        token: String,
        path: String,
        sink: OutputStream,
        onProgress: (Long, Long?) -> Unit
    ) = withContext(Dispatchers.IO) {
        val url = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
            .path("/api/files/download")
            .appendQueryParameter("path", path)
            .build()
            .toString()
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $token")
            .build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) {
                val text = response.body?.string().orEmpty()
                throw BridgeHttpException(response.code, errorMessage(text, response.code))
            }
            val body = response.body ?: throw IOException("空响应")
            val total = body.contentLength().takeIf { it > 0 }
            body.byteStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                var received = 0L
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    sink.write(buffer, 0, read)
                    received += read
                    onProgress(received, total)
                }
            }
            sink.flush()
        }
    }

    fun terminalWsUrl(
        baseUrl: String,
        mode: String,
        cwd: String,
        resumeId: String?,
        file: String?,
        nodeUuid: String?,
        skip: Boolean,
        force: Boolean = false
    ): String {
        val builder = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
            .scheme(if (baseUrl.startsWith("https", ignoreCase = true)) "wss" else "ws")
            .path("/ws/terminal")
            .appendQueryParameter("mode", mode)
            .appendQueryParameter("cwd", cwd)
            .appendQueryParameter("skip", skip.toString())
            .appendQueryParameter("rows", "24")
            .appendQueryParameter("cols", "80")
        if (!resumeId.isNullOrBlank()) {
            builder.appendQueryParameter("resume_id", resumeId)
        }
        if (!file.isNullOrBlank()) {
            builder.appendQueryParameter("file", file)
        }
        if (!nodeUuid.isNullOrBlank()) {
            builder.appendQueryParameter("node_uuid", nodeUuid)
        }
        if (force) {
            builder.appendQueryParameter("force", "true")
        }
        return builder.build().toString()
    }

    private suspend fun get(url: String, token: String): String = withContext(Dispatchers.IO) {
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $token")
            .build()
        client.newCall(request).execute().use { response ->
            val body = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                throw BridgeHttpException(response.code, errorMessage(body, response.code))
            }
            body
        }
    }

    private fun errorMessage(body: String, code: Int): String {
        return try {
            val obj = json.parseToJsonElement(body).jsonObject
            obj["detail"]?.jsonPrimitive?.contentOrNull
                ?: obj["error"]?.jsonPrimitive?.contentOrNull
                ?: "HTTP $code"
        } catch (_: Exception) {
            "HTTP $code"
        }
    }
}
