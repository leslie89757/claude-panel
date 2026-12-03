package local.guzq.claudepanel

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject

class ChatSocket(
    context: Context,
    baseUrl: String,
    private val token: String,
    file: String,
    cwd: String,
    skip: Boolean,
    private val listener: Listener
) {
    interface Listener {
        fun onReady()
        fun onStart(model: String?)
        fun onDelta(text: String)
        fun onAssistantText(text: String)
        fun onTool(name: String, summary: String)
        fun onResult(ok: Boolean, text: String)
        fun onTurnEnd()
        fun onCancelled()
        fun onError(message: String)
        fun onClosed()
    }

    private val main = Handler(Looper.getMainLooper())
    private val client = BridgeHttp.webSocketClient(context.applicationContext)
    private var socket: WebSocket? = null
    private var ready = false
    private var closed = false
    private var pendingPrompt: String? = null

    private val url: String = Uri.parse(baseUrl.trimEnd('/')).buildUpon()
        .scheme(if (baseUrl.startsWith("https", ignoreCase = true)) "wss" else "ws")
        .path("/ws/chat")
        .appendQueryParameter("file", file)
        .appendQueryParameter("cwd", cwd)
        .appendQueryParameter("skip", skip.toString())
        .build()
        .toString()

    fun connect() {
        if (socket != null || closed) return
        val request = Request.Builder().url(url).build()
        socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send(
                    JSONObject()
                        .put("type", "auth")
                        .put("token", token)
                        .toString()
                )
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                handle(text)
            }

            override fun onFailure(
                webSocket: WebSocket,
                throwable: Throwable,
                response: Response?
            ) {
                main.post {
                    if (!closed) {
                        listener.onError(throwable.message ?: "连接已断开")
                        listener.onClosed()
                    }
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                main.post {
                    if (!closed) listener.onClosed()
                }
            }
        })
    }

    fun sendPrompt(text: String) {
        if (closed) return
        if (ready) {
            sendPromptNow(text)
        } else {
            pendingPrompt = text
        }
    }

    fun cancel() {
        if (closed || !ready) return
        socket?.send(JSONObject().put("type", "cancel").toString())
    }

    fun close() {
        if (closed) return
        closed = true
        ready = false
        pendingPrompt = null
        socket?.close(1000, null)
        socket = null
    }

    private fun sendPromptNow(text: String) {
        socket?.send(
            JSONObject()
                .put("type", "prompt")
                .put("text", text)
                .toString()
        )
    }

    private fun handle(text: String) {
        val data = try {
            JSONObject(text)
        } catch (_: Exception) {
            return
        }
        when (data.optString("type")) {
            "ready" -> main.post {
                ready = true
                listener.onReady()
                pendingPrompt?.let { prompt ->
                    pendingPrompt = null
                    sendPromptNow(prompt)
                }
            }
            "start" -> {
                val model = data.optString("model").takeIf { it.isNotBlank() }
                main.post { listener.onStart(model) }
            }
            "delta" -> {
                val delta = data.optString("text")
                if (delta.isNotEmpty()) main.post { listener.onDelta(delta) }
            }
            "assistant_text" -> {
                val value = data.optString("text")
                if (value.isNotEmpty()) main.post { listener.onAssistantText(value) }
            }
            "tool" -> {
                val name = data.optString("name").ifBlank { "tool" }
                val summary = data.optString("summary")
                main.post { listener.onTool(name, summary) }
            }
            "result" -> {
                val ok = !data.optBoolean("is_error", false)
                val result = data.optString("result")
                main.post { listener.onResult(ok, result) }
            }
            "turn_end" -> main.post { listener.onTurnEnd() }
            "cancelled" -> main.post { listener.onCancelled() }
            "error" -> {
                val message = data.optString("message").ifBlank { "发送失败" }
                main.post { listener.onError(message) }
            }
        }
    }
}
