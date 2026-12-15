package local.guzq.claudepanel

import android.content.Context

class BridgeSettings(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("claude_bridge", Context.MODE_PRIVATE)

    var baseUrl: String
        get() = prefs.getString("base_url", DEFAULT_BASE_URL) ?: DEFAULT_BASE_URL
        set(value) { prefs.edit().putString("base_url", value.trim()).apply() }

    var token: String
        get() = prefs.getString("token", "") ?: ""
        set(value) { prefs.edit().putString("token", value.trim()).apply() }

    var lastCwd: String
        get() = prefs.getString("last_cwd", "/Users/YOUR_USER") ?: "/Users/YOUR_USER"
        set(value) { prefs.edit().putString("last_cwd", value.trim()).apply() }

    var skipPermissions: Boolean
        get() = prefs.getBoolean("skip_permissions", true)
        set(value) { prefs.edit().putBoolean("skip_permissions", value).apply() }

    var localSource: String
        get() = prefs.getString("local_source", "app") ?: "app"
        set(value) { prefs.edit().putString("local_source", value).apply() }

    var localTreeUri: String
        get() = prefs.getString("local_tree_uri", "") ?: ""
        set(value) { prefs.edit().putString("local_tree_uri", value).apply() }

    companion object {
        const val DEFAULT_BASE_URL = "https://192.168.1.100:18787"
    }
}
